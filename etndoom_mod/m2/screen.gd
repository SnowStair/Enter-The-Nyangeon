extends Control

# 本轮仅提供数据/demo 探针；俯视场景和双 HUD 在后续工作包接入。
const TICRATE := 35.0
const MAX_BACKLOG := 350.0
var entry: Node
var bridge: RefCounted
var picture: TextureRect
var status: Label
var texture: ImageTexture
var previous_usec := 0
var accumulator := 0.0
var stopped := false
var last_event_seq := 0
var frame_count := 0
var channel_usec := 0
var accepted_world := 0

func _ready() -> void:
	name = "ETNDOOM_M2"
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var background := ColorRect.new()
	background.color = Color.BLACK
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(column)
	var tools := HBoxContainer.new()
	column.add_child(tools)
	for spec in [["返回 ETN（F10）", _return], ["暂停/继续（Esc）", _toggle_pause]]:
		var button := Button.new()
		button.text = spec[0]
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(spec[1])
		tools.add_child(button)
	picture = TextureRect.new()
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	picture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(picture)
	status = Label.new()
	status.add_theme_font_size_override("font_size", 13)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.text = "M2 数据与 demo 探针 · " + bridge.demo_mode
	column.add_child(status)
	previous_usec = Time.get_ticks_usec()
	accepted_world = bridge.world_epoch
	_consume_events()
	_draw_frame()

func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE:
			_toggle_pause()
		elif event.physical_keycode == KEY_F10:
			_return()
		else:
			return
		get_viewport().set_input_as_handled()

func _notification(what: int) -> void:
	if bridge == null or not bridge.running:
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		bridge.set_paused(true, "focus")
		accumulator = 0.0
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		bridge.set_paused(false, "focus")
		previous_usec = Time.get_ticks_usec()

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var seconds := float(now - previous_usec) / 1000000.0
	previous_usec = now
	if stopped or not bridge.running:
		return
	if bridge.paused:
		accumulator = 0.0
		return
	var count := 128 if bridge.demo_mode == "timedemo" else 0
	if bridge.demo_mode != "timedemo":
		accumulator += seconds * TICRATE
		if accumulator > MAX_BACKLOG:
			bridge.set_paused(true, "overload")
			stopped = true
			status.text = "模拟欠账超过 350 tic，已停止；请返回后重入。"
			return
		count = mini(int(accumulator), 8)
	for i in count:
		if not _consume_events():
			return
		var previous_world: int = bridge.world_epoch
		var step: Dictionary = bridge.command({}, false) if bridge.demo_mode == "live" else bridge.step_demo(1)
		if not step.get("ok", false):
			_fail(step)
			return
		var executed := int(step.get("executed", 0))
		if bridge.demo_mode != "timedemo":
			accumulator -= executed
		var start := Time.get_ticks_usec()
		var frame: Dictionary = bridge.presentation_frame()
		channel_usec = Time.get_ticks_usec() - start
		if not frame.get("ok", false):
			_fail(frame)
			return
		frame_count += 1
		status.text = "%s · tic %d · 表现帧 %d 字节 · 通道 %d μs" % [bridge.demo_mode, bridge.next_tic, frame.data.size(), channel_usec]
		if executed == 0 and bridge.demo_mode != "live":
			stopped = true
			var result: Dictionary = bridge.demo_result()
			var completion_text := ""
			for completion in result.get("completions", []):
				completion_text += " · %d 秒" % int(completion.seconds)
			status.text = "回放已结束%s%s · 可返回 ETN" % [completion_text, " · 检测到玩家死亡" if result.get("first_death") != null else ""]
			print("M2_DEMO_RESULT " + JSON.stringify(result))
			break
		if not _consume_events():
			return
		if bridge.world_epoch != previous_world:
			# 世界替换在本显示边界提交，下一帧再继续剩余欠账。
			break
		if accepted_world != bridge.world_epoch:
			accepted_world = bridge.world_epoch
			break
	_draw_frame()

func _consume_events() -> bool:
	# 本探针为唯一消费者，未来 renderer 接入后在同一分发边界统一 ack。
	for page in 64:
		var batch: Dictionary = bridge.read_events(last_event_seq)
		if not batch.get("ok", false):
			_fail(batch)
			return false
		if batch.events.is_empty():
			return true
		last_event_seq = int(batch.latest_seq)
		var ack: Dictionary = bridge.acknowledge_events(last_event_seq)
		if not ack.get("ok", false):
			_fail(ack)
			return false
	_fail({"error": "事件分发超过有界页数"})
	return false

func _draw_frame() -> void:
	var bytes: PackedByteArray = bridge.framebuffer()
	if bytes.size() != 320 * 200 * 4:
		return
	var image := Image.create_from_data(320, 200, false, Image.FORMAT_RGBA8, bytes)
	if texture == null:
		texture = ImageTexture.create_from_image(image)
		picture.texture = texture
	else:
		texture.update(image)

func _toggle_pause() -> void:
	if not bridge.running or stopped:
		return
	var result: Dictionary = bridge.set_paused(not bridge.pause_reasons.has("manual"), "manual")
	accumulator = 0.0
	previous_usec = Time.get_ticks_usec()
	if not result.get("ok", false):
		_fail(result)

func _fail(result: Dictionary) -> void:
	stopped = true
	status.text = "探针停止：" + str(result.get("error", result))
	print("M2_PROBE_FAILURE " + JSON.stringify(result))
	if bridge.running:
		bridge.set_paused(true, "probe_failure")

func _return() -> void:
	stopped = true
	entry.return_to_etn()
