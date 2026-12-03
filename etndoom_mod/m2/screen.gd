extends Control

const COORDINATES := preload("coordinates.gd")
const INPUT_ADAPTER := preload("input_adapter.gd")
const WORLD := preload("world_view.gd")
const CACHE := preload("resource_cache.gd")
const ENTITIES := preload("entity_view.gd")
const HUD := preload("hud.gd")
const EXPLORATION := preload("exploration.gd")
const EXPLORATION_SAVE := preload("exploration_save.gd")
const AIM_PICKER := preload("aim_picker.gd")
const TICRATE := 35.0
const MAX_BACKLOG := 350.0
var entry: Node
var bridge: RefCounted
var picture: TextureRect
var view: TextureRect
var viewport: SubViewport
var camera: Camera3D
var world: Node3D
var entities: Node3D
var cache: RefCounted
var input_adapter := INPUT_ADAPTER.new()
var hud: Control
var status: Label
var notice: Label
var texture: ImageTexture
var native_frame_bytes := PackedByteArray()
var slot: SpinBox
var new_game_dialog: ConfirmationDialog
var current_frame: Dictionary = {}
var previous_usec := 0
var accumulator := 0.0
var stopped := false
var last_event_seq := 0
var frame_count := 0
var channel_usec := 0
var accepted_world := -1
var overview := false
var readability_enabled := true
var readability_button: Button
var game_size := 960.0
var overview_size := 1600.0
var overview_focus := Vector3.ZERO
var camera_distance := 8192.0
var initialized := false
var timings: Dictionary = {}
var cold_load_usec := 0
var mouse_position := Vector2(INF, INF)
var fog: RefCounted = EXPLORATION.new()
var pending_fog_load := -1
var fog_notice := ""
var aim_picker: RefCounted = AIM_PICKER.new()
var last_aim_pick: Dictionary = {}

func _ready() -> void:
	var cold_start := Time.get_ticks_usec()
	name = "ETNDOOM_M2"
	process_mode = Node.PROCESS_MODE_ALWAYS
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var background := ColorRect.new()
	background.color = Color("10151c")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	column.add_theme_constant_override("separation", 2)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(column)
	var toolbar := HBoxContainer.new()
	column.add_child(toolbar)
	for spec in [["返回 F10", _return], ["暂停 Esc", _toggle_pause], ["俯瞰 Tab", _toggle_overview]]:
		_button(toolbar, spec[0], spec[1])

	readability_button = Button.new()
	readability_button.focus_mode = Control.FOCUS_NONE
	readability_button.add_theme_font_size_override("font_size", 12)
	readability_button.pressed.connect(func(): set_readability_enabled(not readability_enabled))
	toolbar.add_child(readability_button)
	_update_readability_label()
	if bridge.demo_mode == "live":
		_button(toolbar, "新局", _new_game)
		_button(toolbar, "重开 F5", func(): _control("restart_level"))
		_button(toolbar, "确认 Enter", _confirm)
		var savebar := HBoxContainer.new()
		column.add_child(savebar)
		_button(savebar, "保存 F6", func(): _control("save", int(slot.value) - 1))
		_button(savebar, "读取 F7", func(): _control("load", int(slot.value) - 1))
		slot = SpinBox.new()
		slot.min_value = 1
		slot.max_value = 8
		slot.value = 1
		slot.prefix = "槽"
		slot.get_line_edit().focus_entered.connect(input_adapter.clear)
		savebar.add_child(slot)
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(body)
	view = TextureRect.new()
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_SCALE
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.mouse_filter = Control.MOUSE_FILTER_PASS
	view.mouse_default_cursor_shape = Control.CURSOR_CROSS
	view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	body.add_child(view)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = Vector2i(960, 720)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.gui_disable_input = true
	view.add_child(viewport)
	view.texture = viewport.get_texture()
	world = WORLD.new()
	viewport.add_child(world)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.rotation_degrees = Vector3(-45, 45, 0)
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	viewport.add_child(camera)
	camera.make_current()
	entities = ENTITIES.new()
	viewport.add_child(entities)
	var sidebar := VBoxContainer.new()
	sidebar.custom_minimum_size.x = 208
	sidebar.mouse_filter = Control.MOUSE_FILTER_STOP
	body.add_child(sidebar)
	hud = HUD.new()
	hud.custom_minimum_size = Vector2(208, 102)
	sidebar.add_child(hud)
	var hud_result: Dictionary = hud.build()
	picture = TextureRect.new()
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	picture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	picture.mouse_filter = Control.MOUSE_FILTER_STOP
	sidebar.add_child(picture)
	var reference := Label.new()
	reference.text = "DOOM 原生画面 / HUD"
	reference.add_theme_font_size_override("font_size", 11)
	sidebar.add_child(reference)
	status = Label.new()
	status.add_theme_font_size_override("font_size", 11)
	column.add_child(status)
	notice = Label.new()
	notice.add_theme_font_size_override("font_size", 11)
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice.text = "WASD 屏幕移动 · Shift 跑 · 鼠标朝向/左键开火 · E 使用 · 1–7 武器" if bridge.demo_mode == "live" else "回放中 · Tab 切换俯瞰 · Esc 暂停 · F10 返回"
	column.add_child(notice)
	if not hud_result.ok:
		_fail(hud_result)
		return
	cache = CACHE.new()
	var opened: Dictionary = cache.open(bridge)
	if not opened.get("ok", false):
		_fail(opened)
		return
	var result: Dictionary = entities.build(cache, cache.directory, camera, world.lighting.texture)
	if not result.get("ok", false):
		_fail(result)
		return
	entities.momoi.set_readability_enabled(readability_enabled)
	if bridge.demo_mode == "live":
		_build_new_game_dialog()
	initialized = true
	if not _consume_events() or not _refresh_presentation():
		return
	_resize_viewport()
	_update_camera(1.0)
	_draw_frame()
	previous_usec = Time.get_ticks_usec()
	cold_load_usec = previous_usec - cold_start
	print("M2_VIEW_READY " + JSON.stringify({"world_epoch": accepted_world, "render_size": viewport.size, "mode": bridge.demo_mode}))

func _button(parent: Node, label: String, action: Callable) -> void:
	var button := Button.new()
	button.text = label
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 12)
	button.pressed.connect(func():
		input_adapter.clear()
		action.call())
	parent.add_child(button)

func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		mouse_position = event.position
	# Tab 必须在 GUI 默认焦点遍历前处理；输入框/新局弹窗仍保留自己的键盘导航。
	if initialized and event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if key == KEY_TAB and get_viewport().gui_get_focus_owner() == null and (new_game_dialog == null or not new_game_dialog.visible):
			_toggle_overview()
			get_viewport().set_input_as_handled()
			return
	# release 必须在 UI 捕获前清掉已有状态；press 只由未处理事件进入 gameplay。
	if event is InputEventKey and not event.pressed:
		input_adapter.handle_event(event)
	elif event is InputEventMouseButton and not event.pressed:
		input_adapter.handle_event(event)
	elif event is InputEventMouseButton and event.pressed and not _pointer().get("ok", false):
		input_adapter.clear()

func _unhandled_input(event: InputEvent) -> void:
	if not initialized:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		match key:
			KEY_F10: _return()
			KEY_ESCAPE: _toggle_pause()
			KEY_TAB: _toggle_overview()
			KEY_F8: set_readability_enabled(not readability_enabled)
			KEY_MINUS: game_size = minf(game_size + 10.0, 1600.0)
			KEY_EQUAL: game_size = maxf(game_size - 10.0, 640.0)
			KEY_F5: _control("restart_level")
			KEY_F6: _control("save", int(slot.value) - 1 if slot != null else 0)
			KEY_F7: _control("load", int(slot.value) - 1 if slot != null else 0)
			KEY_ENTER, KEY_KP_ENTER: _confirm()
			_:
				if bridge.demo_mode == "live" and not stopped and not bridge.paused and input_adapter.handle_event(event):
					get_viewport().set_input_as_handled()
				return
		get_viewport().set_input_as_handled()
	elif bridge.demo_mode == "live" and not stopped and not bridge.paused:
		if event is InputEventMouseButton and not _pointer().get("ok", false):
			return
		if input_adapter.handle_event(event):
			get_viewport().set_input_as_handled()

func _pointer() -> Dictionary:
	if view == null or not is_instance_valid(view) or not mouse_position.is_finite():
		return {"ok": false}
	var local := view.get_global_transform_with_canvas().affine_inverse() * mouse_position
	return COORDINATES.viewport_point_from_rect(local, Rect2(Vector2.ZERO, view.size), Vector2(viewport.size))

func _notification(what: int) -> void:
	if not initialized or bridge == null or not bridge.running:
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_set_pause(true, "focus")
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_set_pause(false, "focus")

func _process(_delta: float) -> void:
	if not initialized:
		return
	var now := Time.get_ticks_usec()
	var seconds := float(now - previous_usec) / 1000000.0
	previous_usec = now
	advance_seconds(seconds)
	_resize_viewport()
	if not current_frame.is_empty() and current_frame.world_valid:
		var display_start := Time.get_ticks_usec()
		var alpha := 1.0 if bridge.paused or stopped or bridge.demo_mode == "timedemo" else clampf(accumulator, 0.0, 1.0)
		entities.interpolate(alpha)
		_update_camera(alpha)
		timings.interpolate_camera_usec = Time.get_ticks_usec() - display_start

func advance_seconds(seconds: float) -> Dictionary:
	if not initialized or stopped or not bridge.running:
		return {"ok": false, "executed": 0}
	if seconds < 0.0 or not is_finite(seconds):
		return {"ok": false, "error": "显示间隔无效"}
	if not _consume_events():
		return {"ok": false}
	if bridge.paused:
		input_adapter.clear()
		accumulator = 0.0
		return {"ok": true, "executed": 0}
	var count := 128 if bridge.demo_mode == "timedemo" else 0
	if bridge.demo_mode != "timedemo":
		accumulator += seconds * TICRATE
		if accumulator > MAX_BACKLOG:
			_fail({"error": "模拟欠账超过 350 tic，请重开或返回。"}, "overload")
			return {"ok": false}
		count = mini(int(accumulator + 0.000000001), 8)
	var executed_total := 0
	# 从当前显示相机/几何取点一次；同一显示帧补多个tic时复用显示目标，
	# 每tic再用最新原生玩家位置求yaw，避免补帧中拾取到尚未显示的运动状态。
	var pointer := _pointer()
	last_aim_pick = {}
	if count > 0 and bridge.demo_mode == "live" and pointer.get("ok", false) and current_frame.get("world_valid", false):
		var aim_start := Time.get_ticks_usec()
		last_aim_pick = aim_picker.pick(camera, pointer.point, world, entities)
		timings.aim_usec = Time.get_ticks_usec() - aim_start
	for i in count:
		var previous_world: int = bridge.world_epoch
		var step_start := Time.get_ticks_usec()
		var step: Dictionary
		if bridge.demo_mode == "live":
			var cmd := input_adapter.build_command(current_frame, camera, pointer.get("point", Vector2.ZERO), pointer.get("ok", false), bridge.jump_enabled, last_aim_pick)
			step = bridge.command(cmd, false)
		else:
			step = bridge.step_demo(1)
		timings.native_step_usec = Time.get_ticks_usec() - step_start
		if not step.get("ok", false):
			_fail(step)
			return step
		var executed := int(step.get("executed", 0))
		executed_total += executed
		if bridge.demo_mode != "timedemo":
			accumulator -= executed
		# 同一边界先分发 teleport/world 事件，再接收该 tic 的完整表现状态。
		if not _consume_events() or not _refresh_presentation():
			return {"ok": false}
		if executed == 0 and bridge.demo_mode != "live":
			stopped = true
			var result: Dictionary = bridge.demo_result()
			var times := ""
			for completion in result.get("completions", []):
				times += " · %d 秒" % int(completion.seconds)
			notice.text = "回放已结束" + times + (" · 检测到死亡" if result.get("first_death") != null else "")
			print("M2_DEMO_RESULT " + JSON.stringify(result))
			break
		if bridge.world_epoch != previous_world:
			# 装图耗时不计入下一显示帧的模拟欠账；已有欠账保留。
			previous_usec = Time.get_ticks_usec()
			break
	if count > 0:
		_draw_frame()
	status.text = "%s · tic %d · %s · 欠账 %d%s" % [bridge.demo_mode, bridge.next_tic, "暂停" if bridge.paused else ("俯瞰" if overview else "跟随"), int(accumulator), "（性能不足）" if accumulator >= 70 else ""]
	return {"ok": true, "executed": executed_total, "backlog": int(accumulator)}

func _refresh_presentation() -> bool:
	var start := Time.get_ticks_usec()
	var frame: Dictionary = bridge.presentation_frame()
	channel_usec = Time.get_ticks_usec() - start
	timings.channel_usec = channel_usec
	if not frame.get("ok", false):
		_fail(frame)
		return false
	var world_start := Time.get_ticks_usec()
	if int(frame.world_epoch) != accepted_world:
		input_adapter.clear()
		aim_picker.clear()
		last_aim_pick = {}
		world.clear_world()
		entities.clear_world()
		fog.clear()
		accepted_world = int(frame.world_epoch)
		if frame.world_valid:
			var map_data: Dictionary = bridge.map_data()
			var built: Dictionary = world.build(map_data, frame, cache)
			if not built.get("ok", false):
				_fail(built)
				return false
			var fog_built: Dictionary = fog.build(map_data)
			if not fog_built.get("ok", false):
				_fail(fog_built)
				return false
			if pending_fog_load >= 0:
				var restored: Dictionary = EXPLORATION_SAVE.read(bridge, pending_fog_load, fog)
				pending_fog_load = -1
				if not restored.get("ok", false):
					fog.seed_mapped(frame)
					fog_notice = str(restored.error)
			if bridge.demo_mode == "live":
				aim_picker.prepare(world)
			_fit_camera()
	elif frame.world_valid:
		var updated: Dictionary = world.apply_frame(frame)
		if not updated.get("ok", false):
			_fail(updated)
			return false
	if frame.world_valid:
		world.set_lighting_extralight(int(frame.effective_extralight))
	else:
		world.lighting.reset()
	world.visible = frame.world_valid
	entities.visible = frame.world_valid
	timings.world_usec = Time.get_ticks_usec() - world_start
	if frame.world_valid:
		var exploration_start := Time.get_ticks_usec()
		var exploration: Dictionary = fog.update(frame, world.height_changed)
		if not exploration.get("ok", false):
			_fail(exploration)
			return false
		world.set_exploration(fog.seen_sectors)
		entities.set_exploration(fog.seen_sectors)
		timings.exploration_usec = Time.get_ticks_usec() - exploration_start
		var entity_start := Time.get_ticks_usec()
		var rendered: Dictionary = entities.apply_frame(frame)
		if not rendered.get("ok", false):
			_fail(rendered)
			return false
		if world.height_changed:
			# 地图高度目前按 tic 离散提交，实体在同一边界落位，避免平台与脚底错层。
			entities.reset_interpolation()
			_fit_camera()
		timings.entities_usec = Time.get_ticks_usec() - entity_start
	if not current_frame.is_empty() and int(current_frame.gamestate) != int(frame.gamestate):
		input_adapter.clear()
	if not frame.world_valid:
		input_adapter.clear()
		notice.text = "结算 / 结束流程：在右侧原生画面查看，Enter 确认，F10 返回。" if bridge.demo_mode == "live" else "回放结算中"
	current_frame = frame
	var hud_start := Time.get_ticks_usec()
	hud.apply_frame(frame)
	timings.hud_usec = Time.get_ticks_usec() - hud_start
	if frame.world_valid:
		view.texture = viewport.get_texture()
		view.stretch_mode = TextureRect.STRETCH_SCALE
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	frame_count += 1
	return true

func _consume_events() -> bool:
	for page in 64:
		var batch: Dictionary = bridge.read_events(last_event_seq)
		if not batch.get("ok", false):
			_fail(batch)
			return false
		if batch.events.is_empty():
			return true
		if entities != null:
			entities.consume_events(batch.events)
		for item in batch.events:
			if item.type in ["world_changed", "paused", "resumed", "pause_reasons_changed"]:
				input_adapter.clear()
			if item.type == "request_failed":
				notice.text = "操作失败：" + str(item.payload.get("error", item.payload))
			elif item.type == "request_completed":
				notice.text = "操作已完成：" + str(item.payload.get("operation", ""))
		last_event_seq = int(batch.latest_seq)
		var ack: Dictionary = bridge.acknowledge_events(last_event_seq)
		if not ack.get("ok", false):
			_fail(ack)
			return false
	_fail({"error": "事件分发超过有界页数"})
	return false

func _draw_frame() -> void:
	var started := Time.get_ticks_usec()
	var dimensions: Dictionary = bridge.dimensions()
	var width := int(dimensions.get("width", 0))
	var height := int(dimensions.get("height", 0))
	var bytes: PackedByteArray = bridge.framebuffer()
	if width <= 0 or height <= 0 or bytes.size() != width * height * 4:
		_fail({"error": "原生画面读取失败"})
		return
	native_frame_bytes = bytes
	var image := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, bytes)
	if texture == null or texture.get_size() != Vector2(width, height):
		texture = ImageTexture.create_from_image(image)
		picture.texture = texture
	else:
		texture.update(image)
	if not current_frame.get("world_valid", false):
		view.texture = texture
		view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	timings.framebuffer_usec = Time.get_ticks_usec() - started

func _resize_viewport() -> void:
	if view.size.x < 1 or view.size.y < 1:
		return
	var scale_factor := get_viewport().get_screen_transform().get_scale().abs()
	var target := Vector2i((view.size * scale_factor).round())
	target.x = clampi(target.x, 2, 2560)
	target.y = clampi(target.y, 2, 1440)
	if viewport.size != target:
		viewport.size = target
		_fit_camera()

func _fit_camera() -> void:
	var points: PackedVector3Array = world.geometry_points
	if points.is_empty():
		return
	var inverse := camera.basis.inverse()
	var first := inverse * points[0]
	var minimum := first
	var maximum := first
	for point in points:
		var p := inverse * point
		minimum = minimum.min(p)
		maximum = maximum.max(p)
	var center := (minimum + maximum) * 0.5
	overview_focus = camera.basis * center
	var aspect := float(viewport.size.x) / maxf(viewport.size.y, 1.0)
	overview_size = maxf(maximum.y - minimum.y + 256.0, (maximum.x - minimum.x + 256.0) / aspect) * 1.1
	camera_distance = maxf((maximum - minimum).length() + 4096.0, 8192.0)
	camera.near = 1.0
	camera.far = camera_distance * 2.0 + 8192.0

func _update_camera(alpha: float) -> void:
	var player: Vector3 = entities.player_position(alpha)
	var focus: Vector3 = overview_focus if overview else player + Vector3(0, 28, 0)
	camera.size = overview_size if overview else game_size
	camera.position = focus + camera.basis.z * camera_distance
	if world.visible:
		world.set_lighting_player(player)
	world.set_readability(readability_enabled, player, camera.basis.z, not overview)

func set_readability_enabled(value: bool) -> void:
	readability_enabled = value
	input_adapter.clear()
	_update_readability_label()
	if initialized:
		entities.momoi.set_readability_enabled(value)
		_update_camera(1.0 if bridge.paused or stopped else clampf(accumulator, 0.0, 1.0))

func _update_readability_label() -> void:
	if readability_button != null:
		readability_button.text = "可读增强 F8" if readability_enabled else "自然遮挡 F8"
		readability_button.tooltip_text = "切换局部剖切、高差边线和主角暗部亮度；俯瞰时显示完整墙面。"

func _toggle_overview() -> void:
	overview = not overview
	input_adapter.clear()
	entities.reset_interpolation()
	_update_camera(1.0)

func _set_pause(value: bool, reason: String = "manual") -> void:
	if not bridge.running:
		return
	if not _consume_events():
		return
	var result: Dictionary = bridge.set_paused(value, reason)
	input_adapter.clear()
	mouse_position = Vector2(INF, INF)
	accumulator = 0.0
	previous_usec = Time.get_ticks_usec()
	if not result.get("ok", false):
		_fail(result)
	elif initialized:
		_refresh_presentation()
		entities.reset_interpolation()
		_update_camera(1.0)
		_draw_frame()
		status.text = "已暂停（Esc 继续）" if bridge.paused else "已继续"

func _toggle_pause() -> void:
	_set_pause(not bridge.pause_reasons.has("manual"), "manual")

func _control(action: String, a: int = 0, b: int = 0, c: int = 0) -> void:
	input_adapter.clear()
	if not _consume_events():
		return
	var result: Dictionary = bridge.request_flow_action(action, a, b, c)
	notice.text = ("已完成：" if result.get("completed", false) else "已接受：") + action if result.get("ok", false) else "操作失败：" + str(result.get("error", result))
	if result.get("ok", false):
		if action == "load":
			pending_fog_load = a
			fog_notice = ""
		if action in ["load", "restart_level", "reborn", "new_game"]:
			stopped = false
			accumulator = 0.0
			bridge.set_paused(false, "probe_failure")
			bridge.set_paused(false, "overload")
		if _consume_events() and _refresh_presentation():
			_update_camera(1.0)
			_draw_frame()
			if action == "save" and result.get("completed", false):
				var saved: Dictionary = EXPLORATION_SAVE.write(bridge, a, fog)
				if not saved.get("ok", false):
					notice.text = str(saved.error)
			if not fog_notice.is_empty():
				notice.text = fog_notice
				fog_notice = ""
	elif not bridge.running:
		_fail(result)
	previous_usec = Time.get_ticks_usec()

func _confirm() -> void:
	if current_frame.is_empty():
		return
	var words: PackedInt64Array = current_frame.words
	var p: int = current_frame.sections.player.word_offset
	_control("reborn" if current_frame.world_valid and words[p + 6] == 1 else "confirm")

func _build_new_game_dialog() -> void:
	new_game_dialog = ConfirmationDialog.new()
	new_game_dialog.title = "新游戏 · " + entry.options.resource
	new_game_dialog.ok_button_text = "开始"
	new_game_dialog.cancel_button_text = "取消"
	add_child(new_game_dialog)
	var form := VBoxContainer.new()
	new_game_dialog.add_child(form)
	var skill := SpinBox.new()
	skill.prefix = "难度"
	skill.min_value = 1
	skill.max_value = 5
	skill.value = entry.options.skill
	form.add_child(skill)
	var episode := SpinBox.new()
	episode.prefix = "Episode"
	episode.min_value = 1
	episode.max_value = 4 if entry.options.resource in ["doom", "dss"] else 1
	episode.value = entry.options.episode
	form.add_child(episode)
	var map := SpinBox.new()
	map.prefix = "Map"
	map.min_value = 1
	map.max_value = 9 if entry.options.resource in ["doom", "dss"] else (1 if entry.options.resource in ["fixture", "mousetest", "lighttest"] else 32)
	map.value = entry.options.map
	form.add_child(map)
	new_game_dialog.confirmed.connect(func():
		_control("new_game", int(skill.value), int(episode.value), int(map.value))
		_set_pause(false, "dialog"))
	new_game_dialog.canceled.connect(func(): _set_pause(false, "dialog"))

func _new_game() -> void:
	_set_pause(true, "dialog")
	if bridge.pause_reasons.has("dialog"):
		new_game_dialog.popup_centered(Vector2i(340, 180))

func _fail(result: Dictionary, reason: String = "probe_failure") -> void:
	stopped = true
	input_adapter.clear()
	if status != null:
		status.text = "表现停止：" + str(result.get("error", result))
	print("M2_PROBE_FAILURE " + JSON.stringify(result))
	if bridge.running:
		bridge.set_paused(true, reason)

func _return() -> void:
	stopped = true
	input_adapter.clear()
	entry.return_to_etn.call_deferred()

func _exit_tree() -> void:
	input_adapter.clear()
	aim_picker.clear()
	if entities != null:
		entities.close()
	if world != null:
		world.clear_world()
	if cache != null:
		cache.close()
