extends RefCounted
## 仅接收屏幕交付的 gameplay 事件；不轮询本体 InputMap，不修改规则位置或动量。

const COORDINATES := preload("coordinates.gd")
const BAM_MASK := 0xffffffff
const BAM_HALF := 0x80000000
const BAM_STEP := 65536
const GAME_KEYS := [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SHIFT, KEY_CTRL, KEY_E, KEY_SPACE]

var _held: Dictionary = {}
var _mouse_attack := false
var _requested_weapon := -1
var _target_bam := -1

func clear() -> void:
	# 暂停、失焦、UI 接管、死亡、流程/世界切换和返回时调用；恢复后需新的按下事件。
	_held.clear()
	_mouse_attack = false
	_requested_weapon = -1
	_target_bam = -1

func handle_event(event: InputEvent) -> bool:
	# 应从 _unhandled_input 交付；UI 已处理的点击不能到达这里。
	if event is InputEventKey:
		var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if key in GAME_KEYS:
			if not event.echo:
				if event.pressed:
					_held[key] = true
				else:
					_held.erase(key)
			return true
		if key >= KEY_1 and key <= KEY_7:
			if event.pressed and not event.echo:
				_requested_weapon = key - KEY_1
			return true
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_mouse_attack = event.pressed
		return true
	return false

func build_command(frame: Dictionary, camera: Camera3D, viewport_point: Vector2, pointer_valid: bool, jump_enabled: bool, display_target: Dictionary = {}) -> Dictionary:
	if not frame.get("ok", false) or not frame.get("world_valid", false) or int(frame.get("gamestate", -1)) != 0:
		clear()
		return neutral_command()
	var words: PackedInt64Array = frame.words
	var offset: int = frame.sections.player.word_offset
	if words[offset + 6] != 0 or words[offset + 1] <= 0:
		clear()
		return neutral_command()
	var angle := words[offset + 13]
	if pointer_valid:
		var aim := COORDINATES.aim_at_world(display_target.world, words[offset + 10], words[offset + 11]) if display_target.get("ok", false) else COORDINATES.aim_on_plane(camera, viewport_point, words[offset + 10], words[offset + 11], words[offset + 12])
		if aim.get("ok", false):
			_target_bam = int(aim.target_bam)
	var buttons := int(_mouse_attack or _held.has(KEY_CTRL)) | (int(_held.has(KEY_E)) << 1)
	if _requested_weapon >= 0:
		buttons |= 4 | (_requested_weapon << 3)
		_requested_weapon = -1
	var screen_direction := Vector2(int(_held.has(KEY_D)) - int(_held.has(KEY_A)), int(_held.has(KEY_S)) - int(_held.has(KEY_W)))
	return movement_command(screen_direction, angle, angle if _target_bam < 0 else _target_bam, _held.has(KEY_SHIFT), buttons, jump_enabled and _held.has(KEY_SPACE))

static func neutral_command() -> Dictionary:
	return {"forward_move": 0, "side_move": 0, "angle_turn": 0, "buttons": 0, "arti": 0}

static func _round_away(value: float) -> int:
	# 固定半值远离 0，避免平台或语言默认的 bankers rounding 差异。
	return int(floor(value + 0.5)) if value >= 0.0 else -int(floor(-value + 0.5))

static func quantized_turn(current_bam: int, target_bam: int) -> int:
	# 精确 180° 固定取负向；先以整数求最短差，再量化成原生 int16。
	var difference := ((target_bam - current_bam + BAM_HALF) & BAM_MASK) - BAM_HALF
	return clampi(_round_away(float(difference) / float(BAM_STEP)), -32768, 32767)

static func movement_command(screen_direction: Vector2, current_bam: int, target_bam: int, run: bool = false, buttons: int = 0, jump: bool = false) -> Dictionary:
	var turn := quantized_turn(current_bam, target_bam)
	var next_bam := (current_bam + turn * BAM_STEP) & BAM_MASK
	var theta := COORDINATES.bam_to_radians(next_bam)
	var command := {"forward_move": 0, "side_move": 0, "angle_turn": turn, "buttons": buttons & 127, "arti": 128 if jump else 0}
	if not screen_direction.is_finite() or screen_direction == Vector2.ZERO:
		return command
	# WASD 是数字输入：八方向均为完整强度。固定对应 (-45°,45°,0°) 正交相机；
	# 跟随/overview 仅改变位置和尺寸。保留方向映射，不带入旧 525mu/s。
	var sx := float(screen_direction.x)
	var sy := float(screen_direction.y)
	var doom_x := sx * COORDINATES.A + sy
	var doom_y := sx * COORDINATES.A - sy
	var length := sqrt(doom_x * doom_x + doom_y * doom_y)
	doom_x /= length
	doom_y /= length
	var speed := 50.0 if run else 25.0
	# P_MovePlayer 先转向，再沿新 angle / angle-ANG90 施力。
	command.forward_move = clampi(_round_away(speed * (doom_x * cos(theta) + doom_y * sin(theta))), -50, 50)
	command.side_move = clampi(_round_away(speed * (doom_x * sin(theta) - doom_y * cos(theta))), -50, 50)
	return command
