extends "../m1/session.gd"

const MOUSE_TEST := "E:/Enter-The-Nyangeon-ETNDoom/etndoom_mod/wad/MouseTest.wad"
const TEST_MAPS := {
	"mousetest": MOUSE_TEST,
	"lighttest": "E:/Enter-The-Nyangeon-ETNDoom/etndoom_mod/wad/LightTest.wad",
}
# 0.1.0 的身份、控制、事件 ack 与资源服务保持一份实现。
var demo_mode := "live"
var capabilities: Dictionary = {}
var cached_demo_result: Dictionary = {}
var current_presentation: Dictionary = {}
var _frame_decoder: Script

func _open_method() -> String:
	return "open_m2_core"

func _save_directory(resource: String, jump: bool) -> String:
	return ProjectSettings.globalize_path("user://etndoom_m2/saves/" + resource + ("_jump" if jump else "_original"))

func _begin_session(resource: String, jump: bool, _capture_snapshot: bool = true) -> Dictionary:
	current_presentation = {}
	cached_demo_result = {}
	return super._begin_session(resource, jump, false)

func check_capabilities() -> Dictionary:
	if native == null or not native.has_method("probe_m2_core"):
		return _error("capability", "驻留桥接缺少 0.2.x 表现/demo 能力；请退出并安装匹配构建")
	if running:
		return capabilities
	capabilities = _decode(native.call("probe_m2_core", core_path))
	if capabilities.has("error") or not capabilities.get("ok", true):
		return capabilities
	if _frame_decoder == null:
		_frame_decoder = load("res://mods/etndoom_m2/m2/presentation_frame.gd")
	var checked: Dictionary = _frame_decoder.validate_capabilities(capabilities)
	if not checked.get("ok", false):
		return checked
	capabilities["ok"] = true
	return capabilities

func create_session(resource: String = "fixture", jump: bool = false, skill: int = 3, episode: int = 1, map: int = 1) -> Dictionary:
	if running:
		return _error("state", "已有活动会话")
	var checked := check_capabilities()
	if not checked.get("ok", false):
		return checked
	demo_mode = "live"
	if TEST_MAPS.has(resource):
		if episode != 1 or map != 1:
			return _error("resource", "%s 夹具仅允许 MAP01" % resource)
		var save_dir := _save_directory(resource, jump)
		DirAccess.make_dir_recursive_absolute(save_dir)
		var opened := _decode(native.call(_open_method(), core_path, IWAD, TEST_MAPS[resource], save_dir, skill, 0, map, int(jump)))
		if not opened.get("ok", false):
			return opened
		return _begin_session(resource, jump, false)
	return super.create_session(resource, jump, skill, episode, map)

func create_demo(resource: String, path: String, mode: String = "playdemo") -> Dictionary:
	if running:
		return _error("state", "已有活动会话")
	if resource not in ["doom", "doom2"] or mode not in ["playdemo", "timedemo"]:
		return _error("demo", "demo 只接受纯 doom / doom2 和 playdemo / timedemo")
	if not path.is_absolute_path() or not FileAccess.file_exists(path):
		return _error("demo", "demo 必须是存在的绝对路径")
	var checked := check_capabilities()
	if not checked.get("ok", false):
		return checked
	var save_dir := ProjectSettings.globalize_path("user://etndoom_m2/demo/" + resource)
	DirAccess.make_dir_recursive_absolute(save_dir)
	var result := _decode(native.call("open_demo_core", core_path, DOOM if resource == "doom" else IWAD, path, save_dir, 1 if mode == "playdemo" else 2))
	if not result.get("ok", false):
		return result
	demo_mode = mode
	result = _begin_session(resource, false, false)
	result["demo"] = demo_result()
	return result

func submit_commands(commands: Array) -> Dictionary:
	if demo_mode != "live":
		return _error("demo_input", "原生 demo 独占 gameplay 输入")
	return super.submit_commands(commands)

func step(count: int = 1, capture_snapshot: bool = false) -> Dictionary:
	if demo_mode == "live":
		return super.step(count, capture_snapshot)
	return step_demo(count)

func command(values: Dictionary = {}, capture_snapshot: bool = false) -> Dictionary:
	if demo_mode != "live":
		return _error("demo_input", "demo 回放不能混入现场命令")
	return super.command(values, capture_snapshot)

func step_demo(count: int = 1) -> Dictionary:
	if not running or failed or demo_mode == "live":
		return _error("demo", "没有可推进的 demo 会话")
	if count < 0 or count > COMMAND_CAPACITY:
		return _error("count", "step 数量超界")
	if paused:
		return {"ok": true, "executed": 0, "paused": true, "next_tic": next_tic}
	var executed := 0
	var state: Dictionary = {}
	for i in count:
		if events.size() >= EVENT_CAPACITY - 4:
			break
		var result := _decode(native.call("demo_step_core"))
		if not result.get("ok", false):
			cached_demo_result = _decode(native.call("demo_result_json"))
			return _stop_failed_session(result)
		var actual := int(result.get("executed", -1))
		if actual not in [0, 1] or not result.get("status") is Dictionary:
			return _stop_failed_session(_error("demo_step", "原生 demo 步进结果无效"))
		state = result.status
		next_tic += actual
		executed += actual
		snapshot_seq += actual
		var changed := _check_world(state)
		_collect_native_events()
		if failed:
			return _stop_failed_session(last_error)
		if actual == 0 or changed:
			break
	if state.is_empty():
		state = _decode(native.call("status_json"))
	return {"ok": true, "executed": executed, "next_tic": next_tic, "status": _decorate(state)}

func request_flow_action(action: String, arg0: int = 0, arg1: int = 0, arg2: int = 0) -> Dictionary:
	if action == "new_game" and TEST_MAPS.has(resource_id) and (arg1 not in [0, 1] or arg2 != 1):
		return _error("resource", "%s 新游戏入口仅允许 MAP01" % resource_id)
	if demo_mode != "live" and action != "pause":
		return _error("demo_control", "回放只允许暂停或取消，不允许改变游戏状态")
	return super.request_flow_action(action, arg0, arg1, arg2)

func presentation_info() -> Dictionary:
	if not running:
		return _error("state", "无活动会话")
	return _decode(native.call("presentation_info_json"))

func presentation_frame() -> Dictionary:
	if not running:
		return _error("state", "无活动会话")
	var value = native.call("presentation_frame")
	if not value is PackedByteArray:
		return _decode(str(value))
	if _frame_decoder == null:
		_frame_decoder = load("res://mods/etndoom_m2/m2/presentation_frame.gd")
	var frame: Dictionary = _frame_decoder.decode(value)
	if not frame.get("ok", false):
		return frame
	if str(frame.get("core_world_epoch", "")) != _core_world:
		return _error("presentation_identity", "表现帧与已接受世界身份不一致")
	frame["session_epoch"] = session_epoch
	frame["world_epoch"] = world_epoch
	frame["snapshot_seq"] = snapshot_seq
	frame["next_tic"] = next_tic
	current_presentation = frame
	return frame

func demo_result() -> Dictionary:
	if demo_mode == "live":
		return {"ok": false, "error": "非 demo 会话"}
	if running:
		cached_demo_result = _decode(native.call("demo_result_json"))
	return cached_demo_result.duplicate(true)

func cancel_demo() -> Dictionary:
	if not running or demo_mode == "live":
		return _error("demo", "没有活动 demo")
	cached_demo_result = _decode(native.call("demo_cancel_json"))
	return cached_demo_result.duplicate(true)

func close() -> Dictionary:
	if running and demo_mode != "live":
		cached_demo_result = _decode(native.call("demo_cancel_json"))
	current_presentation = {}
	return super.close()
