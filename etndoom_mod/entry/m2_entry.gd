extends Node

const MOD_ID := "etndoom_m2"
const PREFIX := "res://mods/etndoom_m2/"
var bridge: RefCounted
var ready_ok := false
var failure: Dictionary = {}
var host_info: Dictionary = {}
var deployment: Dictionary = {}
var options: Dictionary = {}
var screen: Control
var previous_scene: Node
var previous_mouse := Input.MOUSE_MODE_VISIBLE
var bgm_states: Array[Dictionary] = []
var reenter: CanvasLayer

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	options = parse_arguments(OS.get_cmdline_user_args())
	if not options.enabled:
		return
	host_info = {"engine": Engine.get_version_info(), "architecture": Engine.get_architecture_name(), "exe": OS.get_executable_path(), "user_dir": OS.get_user_data_dir()}
	print("M2_ENTRY " + JSON.stringify({"host": host_info, "options": options}))
	if not options.error.is_empty():
		_fail("arguments", options.error)
	else:
		_bootstrap.call_deferred()

static func parse_arguments(args: PackedStringArray) -> Dictionary:
	var result := {"enabled": "--etndoom=m2" in args, "probe": false, "resource": "fixture", "demo": "", "mode": "live", "jump": false, "skill": 3, "episode": 1, "map": 1, "error": ""}
	var seen: Dictionary = {}
	for arg in args:
		var key := arg.get_slice("=", 0)
		if key not in ["--m2-probe", "--m2-resource", "--m2-demo", "--m2-mode", "--m2-jump", "--m2-skill", "--m2-episode", "--m2-map"]:
			continue
		if seen.has(key):
			result.error = "参数重复：" + key
		seen[key] = true
		if key == "--m2-probe":
			result.probe = arg == key
			if not result.probe:
				result.error = "--m2-probe 不接受值"
			continue
		if not arg.begins_with(key + "="):
			result.error = "参数缺少值：" + key
			continue
		var value := arg.substr(key.length() + 1)
		var field := key.trim_prefix("--m2-")
		if field == "jump":
			if value not in ["on", "off"]:
				result.error = "--m2-jump 只接受 on/off"
			result.jump = value == "on"
		elif field in ["skill", "episode", "map"]:
			if not value.is_valid_int():
				result.error = "参数需要整数：" + key
			else:
				result[field] = int(value)
		else:
			result[field] = value
	if not result.demo.is_empty() and not seen.has("--m2-mode"):
		result.mode = "playdemo"
	if result.resource not in ["fixture", "mousetest", "lighttest", "doom2", "doom", "dss"] or result.mode not in ["live", "playdemo", "timedemo"]:
		result.error = "资源或回放模式无效"
	if (result.mode != "live") != (not result.demo.is_empty()):
		result.error = "playdemo/timedemo 需要 --m2-demo；live 不接受 demo"
	if result.mode != "live" and result.resource not in ["doom", "doom2"]:
		result.error = "demo 仅接受对应的纯 doom / doom2 IWAD"
	if result.mode != "live" and result.jump:
		result.error = "demo 不允许改变跳跃规则"
	if result.skill < 1 or result.skill > 5 or result.episode < 1 or result.episode > 4 or result.map < 1 or result.map > 32:
		result.error = "难度或起始地图超出范围"
	return result

func _fail(stage: String, message: String) -> void:
	failure = {"ok": false, "stage": stage, "error": message}
	print("M2_FAILURE " + JSON.stringify(failure))
	push_warning("[ETNDOOM 0.2.3] %s：%s" % [stage, message])
	if not options.get("probe", false):
		var dialog := AcceptDialog.new()
		dialog.title = "ETNDOOM 0.2.3 启动失败"
		dialog.dialog_text = stage + "\n" + message
		add_child(dialog)
		dialog.popup_centered(Vector2i(600, 240))

func _bootstrap() -> void:
	var installed := ""
	for record in get_parent().list_mods():
		if record.id == MOD_ID and record.enabled and record.mounted:
			installed = ProjectSettings.globalize_path(record.dir)
	if installed.is_empty():
		_fail("install_root", "ModManager 未返回已挂载安装根")
		return
	var manifest_path := installed.path_join("native/manifest.json")
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(manifest_path)) if FileAccess.file_exists(manifest_path) else null
	if not manifest is Dictionary or manifest.get("schema", 0) != 1 or not manifest.get("files") is Dictionary:
		_fail("native_manifest", "原生清单缺失或 schema 无效：" + manifest_path)
		return
	var files: Dictionary = manifest.files
	if manifest.get("bridge_abi", 0) != 2 or manifest.get("core_abi", 0) != 2:
		_fail("native_manifest", "0.2.x 需要 ABI 2")
		return
	var packed_identity_path := PREFIX + "build_identity.json"
	var packed_identity = JSON.parse_string(FileAccess.get_file_as_string(packed_identity_path)) if FileAccess.file_exists(packed_identity_path) else null
	if not packed_identity is Dictionary:
		_fail("build_identity", "PCK 内嵌构建身份缺失或无效，请重新安装完整 Mod 包")
		return
	for field in ["schema", "bridge_abi", "core_abi", "build_id", "files"]:
		if not packed_identity.has(field) or not manifest.has(field) or packed_identity[field] != manifest[field]:
			_fail("build_identity", "PCK 与物理原生清单不属于同一构建：%s；请重新安装完整 Mod 包" % field)
			return
	for required in ["etndoom_m1_bridge.dll", "etndoom_crispy_core.dll", "SDL2.dll", "SDL2_mixer.dll"]:
		if not files.has(required):
			_fail("native_manifest", "缺少原生文件声明：" + required)
			return
	var manifest_hash := FileAccess.get_sha256(manifest_path)
	var cache := ProjectSettings.globalize_path("user://etndoom_m2/native/" + manifest_hash)
	DirAccess.make_dir_recursive_absolute(cache)
	for filename in files:
		if filename != str(filename).get_file() or not str(filename).ends_with(".dll"):
			_fail("native_manifest", "原生文件名不合法：" + str(filename))
			return
		var source := installed.path_join("native/" + filename)
		if not FileAccess.file_exists(source) or FileAccess.get_sha256(source) != files[filename]:
			_fail("native_integrity", "原生文件缺失或 SHA-256 不匹配：" + source)
			return
		var target := cache.path_join(filename)
		if FileAccess.file_exists(target) and FileAccess.get_sha256(target) != files[filename]:
			_fail("native_cache", "缓存文件内容损坏，请退出后移除该构建缓存：" + target)
			return
		if not FileAccess.file_exists(target):
			var error := DirAccess.copy_absolute(source, target)
			if error != OK or FileAccess.get_sha256(target) != files[filename]:
				_fail("native_copy", "原生缓存复制失败：%s（%s）" % [target, error_string(error)])
				return
	var extension_path := cache.path_join("etndoom_m2.gdextension")
	if not FileAccess.file_exists(extension_path):
		var file := FileAccess.open(extension_path, FileAccess.WRITE)
		if file == null:
			_fail("extension_file", "不能写入扩展描述：" + extension_path)
			return
		file.store_string('[configuration]\nentry_symbol = "etndoom_m1_init"\ncompatibility_minimum = "4.2"\nreloadable = false\n\n[libraries]\nwindows.x86_64 = "./etndoom_m1_bridge.dll"\n')
		file.close()
	var status := GDExtensionManager.load_extension(extension_path)
	if status not in [GDExtensionManager.LOAD_STATUS_OK, GDExtensionManager.LOAD_STATUS_ALREADY_LOADED] or not ClassDB.class_exists("CrispyDoomBridgeM1"):
		_fail("extension_load", "GDExtension 加载失败：%s；status=%s；Godot=%s" % [extension_path, status, Engine.get_version_info().string])
		return
	# 成功注册后才载入原生接口消费者，避免 preload 解析时序耦合。
	var script = load(PREFIX + "m2/session.gd")
	if script == null or not script.can_instantiate():
		_fail("session_script", "会话脚本加载失败，请检查 Mod 包与运行日志")
		return
	bridge = script.new()
	bridge.setup(cache.path_join("etndoom_crispy_core.dll"))
	var bridge_info: Dictionary = bridge.build_info()
	if int(bridge_info.get("bridge_abi", 0)) != 2 or str(bridge_info.get("bridge_build", "")) != str(manifest.get("build_id", "")):
		bridge.close()
		_fail("bridge_identity", "驻留桥接与当前安装构建不一致，请完整退出 ETN 后重新启动")
		return
	deployment = {"install_root": installed, "cache_root": cache, "manifest_sha256": manifest_hash, "build_id": manifest.get("build_id", ""), "files": files, "extension_status": status, "cache_policy": "保留先前构建缓存，当前构建独立命名"}
	var capabilities: Dictionary = bridge.check_capabilities()
	if not capabilities.get("ok", false):
		_fail("m2_capabilities", str(capabilities.get("error", capabilities)))
		return
	deployment["capabilities"] = capabilities
	ready_ok = true
	print("M2_ENTRY_READY " + JSON.stringify(deployment))
	if not options.probe:
		_create_reentry()
		start_session(options.resource, options.jump)

func _create_reentry() -> void:
	reenter = CanvasLayer.new()
	reenter.layer = 95
	add_child(reenter)
	var button := Button.new()
	button.text = "进入 ETNDOOM 0.2.3（F9）"
	button.position = Vector2(12, 12)
	button.pressed.connect(func(): start_session(options.resource))
	reenter.add_child(button)
	reenter.hide()

func _unhandled_key_input(event: InputEvent) -> void:
	if ready_ok and screen == null and not options.probe and event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_F9:
		start_session(options.resource)
		get_viewport().set_input_as_handled()

func start_session(resource: String = "fixture", _jump: bool = false) -> Dictionary:
	if not ready_ok:
		return {"ok": false, "error": "0.2.x 入口尚未就绪"}
	var result: Dictionary
	if options.mode == "live":
		result = bridge.create_session(resource, options.jump, options.skill, options.episode, options.map)
	else:
		result = bridge.create_demo(resource, options.demo, options.mode)
	if not result.get("ok", false):
		_fail(str(result.get("stage", "create")), str(result.get("error", result)))
		return result
	print("M2_SESSION_READY " + JSON.stringify({"resource": resource, "mode": options.mode, "session_epoch": bridge.session_epoch}))
	if options.probe:
		return result
	var script = load(PREFIX + "m2/screen.gd")
	if script == null or not script.can_instantiate():
		bridge.close()
		_fail("screen_script", "0.2.x 俯视界面加载失败")
		return failure
	reenter.hide()
	previous_mouse = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	previous_scene = get_tree().current_scene
	if previous_scene != null:
		get_tree().root.remove_child(previous_scene)
	bgm_states.clear()
	var sound := get_tree().root.get_node_or_null("SoundManager")
	if sound != null:
		for player in sound.find_children("*", "AudioStreamPlayer", true, false):
			bgm_states.append({"player": player, "paused": player.stream_paused})
			player.stream_paused = true
	screen = script.new()
	screen.entry = self
	screen.bridge = bridge
	get_tree().root.add_child(screen)
	get_tree().current_scene = screen
	return result

func stop_session() -> Dictionary:
	return return_to_etn()

func return_to_etn() -> Dictionary:
	var result: Dictionary = {"ok": true}
	if bridge != null:
		if bridge.demo_mode != "live":
			print("M2_DEMO_RESULT " + JSON.stringify(bridge.cancel_demo() if bridge.running else bridge.demo_result()))
		result = bridge.close()
	if is_instance_valid(screen):
		screen.queue_free()
		screen = null
	if is_instance_valid(previous_scene):
		get_tree().root.add_child(previous_scene)
		get_tree().current_scene = previous_scene
		previous_scene = null
	Input.mouse_mode = previous_mouse
	for state in bgm_states:
		if is_instance_valid(state.player):
			state.player.stream_paused = state.paused
	bgm_states.clear()
	if reenter != null:
		reenter.show()
	print("M2_RETURNED_TO_ETN")
	return result

func _exit_tree() -> void:
	if bridge != null:
		bridge.close()
	if is_instance_valid(previous_scene) and not previous_scene.is_inside_tree():
		previous_scene.free()
