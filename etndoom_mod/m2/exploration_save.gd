extends RefCounted
## 探索显示伴随文件独立于原生存档，以完整 etns 哈希绑定同一次保存。

static func _native_path(session: RefCounted, slot: int) -> String:
	return session._save_directory(session.resource_id, session.jump_enabled).path_join("m1-slot-%d.etns" % slot)

static func write(session: RefCounted, slot: int, fog: RefCounted) -> Dictionary:
	var path := _native_path(session, slot)
	var hash := FileAccess.get_sha256(path)
	if hash.is_empty():
		return {"ok": false, "error": "无法读取原生存档身份，探索记忆未保存"}
	var target := path + ".exploration.json"
	var temporary := target + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "error": "无法写入探索记忆"}
	file.store_string(JSON.stringify({"schema": 1, "save_sha256": hash, "seen": Marshalls.raw_to_base64(fog.seen_sectors)}))
	file.flush()
	var error := file.get_error()
	file.close()
	if error != OK or DirAccess.rename_absolute(temporary, target) != OK:
		return {"ok": false, "error": "探索记忆保存失败，原生存档已保存"}
	return {"ok": true}

static func read(session: RefCounted, slot: int, fog: RefCounted) -> Dictionary:
	var path := _native_path(session, slot)
	var target := path + ".exploration.json"
	if not FileAccess.file_exists(target):
		return {"ok": false, "legacy": true, "error": "此存档没有探索记忆，按原生自动地图恢复已探索区域"}
	var file := FileAccess.open(target, FileAccess.READ)
	if file == null:
		return {"ok": false, "error": "探索记忆无法读取，按原生自动地图恢复"}
	if file.get_length() > 1048576:
		file.close()
		return {"ok": false, "error": "探索记忆超过容量，按原生自动地图恢复"}
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Dictionary or parsed.get("schema") != 1 or not parsed.get("seen") is String or parsed.get("save_sha256", "") != FileAccess.get_sha256(path):
		return {"ok": false, "error": "探索记忆与存档身份不匹配，按原生自动地图恢复"}
	if not fog.restore_seen(Marshalls.base64_to_raw(parsed.seen)):
		return {"ok": false, "error": "探索记忆数据无效，按原生自动地图恢复"}
	return {"ok": true}
