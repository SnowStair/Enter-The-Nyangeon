extends Control
## 从本体场景提取显示节点，入树前移除脚本/连接；不创建 Stats 或写入 PlayerData。

const WEAPONS := ["拳头", "手枪", "霰弹枪", "机枪", "火箭筒", "等离子枪", "BFG9000", "电锯", "双管霰弹枪"]
var controls: Dictionary = {}
var displayed: Dictionary = {}

func build() -> Dictionary:
	var packed := load("res://ui/game_ui.tscn") as PackedScene
	if packed == null:
		return {"ok": false, "error": "ETN HUD 场景缺失"}
	var source := packed.instantiate()
	_strip(source)
	for child_name in ["ColorRect3", "ColorRect2", "ColorRect", "Node2D2", "MarginContainer", "PlayerName", "WeaponName", "AmmoPosition"]:
		var child := source.get_node_or_null(child_name)
		if child != null:
			source.remove_child(child)
			add_child(child)
	source.free()
	for key in ["HP_BAR", "HP_BAR_3", "HP_VAL", "Temporary_HP_BAR", "Temporary_HP_BAR2", "T_HP_VAL", "Ammo", "PlayerName", "WeaponName"]:
		controls[key] = find_child(key, true, false)
		if controls[key] == null:
			return {"ok": false, "error": "ETN HUD 缺少控件：" + key}
	for key in ["Corruption_HP_BAR", "CORRUPTION_VAL", "Life_value"]:
		var node := find_child(key, true, false)
		if node != null:
			node.hide()
	controls.PlayerName.text = "桃井 · DOOM"
	var ammo_caption := find_child("Ammo2", true, false) as Label
	if ammo_caption != null:
		ammo_caption.text = "弹药"
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	return {"ok": true}

func _strip(node: Node) -> void:
	for child in node.get_children():
		_strip(child)
	for signal_info in node.get_signal_list():
		for connection in node.get_signal_connection_list(signal_info.name):
			# Container 自身的 C++ custom callable 负责布局/退出，不属于玩法连接。
			var target: Object = connection.callable.get_object()
			if (int(connection.flags) & CONNECT_PERSIST) != 0 or (not str(connection.callable.get_method()).is_empty() and is_instance_valid(target) and target.get_script() != null):
				node.disconnect(signal_info.name, connection.callable)
	for group in node.get_groups():
		node.remove_from_group(group)
	node.set_script(null)
	if node is Control:
		node.mouse_filter = Control.MOUSE_FILTER_IGNORE

func apply_frame(frame: Dictionary) -> void:
	var words: PackedInt64Array = frame.words
	var p: int = frame.sections.player.word_offset
	var health := words[p + 1]
	var regular := mini(maxi(health, 0), 100)
	var extra := maxi(health - 100, 0)
	var weapon := words[p + 4]
	displayed = {"session_epoch": frame.session_epoch, "world_epoch": frame.world_epoch, "tic": frame.tic, "health": health, "regular": regular, "extra": extra, "weapon": weapon, "ammo_type": words[p + 14], "ammo": words[p + 15], "max_ammo": words[p + 16]}
	controls.HP_VAL.text = "%d/100" % regular
	controls.HP_BAR.value = float(regular) / 100.0
	controls.HP_BAR_3.value = float(regular) / 100.0
	controls.Temporary_HP_BAR2.value = float(regular) / 100.0 if extra > 0 else 0.0
	controls.Temporary_HP_BAR.value = minf(float(extra) / 100.0, 1.0)
	controls.T_HP_VAL.text = "+%d" % extra
	controls.T_HP_VAL.visible = extra > 0
	controls.Ammo.text = "∞" if words[p + 14] == 5 else "%d/%d" % [words[p + 15], words[p + 16]]
	controls.WeaponName.text = WEAPONS[weapon] if weapon >= 0 and weapon < WEAPONS.size() else "武器 %d" % weapon
