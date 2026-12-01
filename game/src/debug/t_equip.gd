extends Node
## Script equipment and battle rewards (ops 0x3d / 0x3e / 0x48). Prints "t_equip: PASS".

class RewardUI extends GameUI:
	var messages: Array[String] = []

	func message(message_text: String) -> void:
		messages.append(message_text)

	func set_black(_on: bool) -> void:
		pass


class RewardBattle extends BattleStage:
	var icon_cells: Array[Vector2i] = []

	func wait(_sec: float) -> void:
		if hud.icon_over.has("cell"):
			icon_cells.append(hud.icon_over.cell)

	func refresh_units() -> void:
		pass

func _check(ok: bool, what: String) -> bool:
	if not ok:
		print("t_equip: FAIL ", what)
	return ok


func run() -> void:
	var ok := true
	Game.new_game_state()
	var p: Person = Game.person(0)
	# code ≥ 2: weapon code − 2, armour code + 0x24 (R_00: person 0 gets weapon code 25 = item 23)
	p.equip_code(0, 25, 0)
	ok = _check(p.weapon == 23 or not p.can_equip(23), "weapon code 25 → %d" % p.weapon) and ok
	p.equip_code(1, 3, 1)
	ok = _check(p.armor == 39 or not p.can_equip(39), "armour code 3 → %d" % p.armor) and ok
	# code 1 takes the item off
	p.equip_code(0, 1, 0)
	ok = _check(p.weapon == -1 and p.weapon_lvl == 0xff, "take off") and ok
	# code 0: default by class and level (0x407fe7)
	p.level = 20
	p.equip_code(0, 0, 0)
	var it := Game.item(p.weapon)
	ok = _check(p.weapon >= 0 and Person.slot_of(it) == 0 and p.weapon % 3 == 1 and p.weapon_lvl == 1, "default weapon lv20 → %d Lv%d" % [p.weapon, p.weapon_lvl]) and ok
	p.level = 50
	p.equip_code(1, 0, 0)
	ok = _check(p.armor >= 0x26 and p.armor <= 0x2b and (p.armor - 0x26) % 3 == 2 and p.armor_lvl == 3 and p.armor_exp == 0xff, "default armour lv50 → %d Lv%d" % [p.armor, p.armor_lvl]) and ok
	# wrong kind for the slot is ignored; level capped at 3 for normal items
	var before := p.weapon
	p.equip_code(0, 0x26 + 2, 0)
	ok = _check(p.weapon == before, "armour id as weapon ignored") and ok
	p.equip_code(0, 2 + before, 9)
	ok = _check(p.weapon_lvl == 3, "level cap") and ok
	ok = _script_equipment() and ok
	ok = await _battle_rewards() and ok
	print("t_equip: PASS" if ok else "t_equip: FAILED")


func _script_equipment() -> bool:
	var ok := true
	var host := ScriptHost.new()
	var p := Game.person(3)
	p.member_byte = 0
	p.armor = 38
	p.accessory = 75
	SpecialFuncs.write_niuniu(40, 0)
	SpecialFuncs.write_niuniu(55, 0)
	host.op_set_equipment({"args": [3, 7, 0, 1, 0, 1]})
	ok = _check(p.armor == 38 and p.accessory == 75, "town item codes 1 reject the wrong item categories") and ok
	ok = _check(SpecialFuncs.read_niuniu()[40] == 0 and SpecialFuncs.read_niuniu()[55] == 0, "a rejected equip leaves the record alone") and ok
	# R_44, before flag 709's equipment choice, the script makes 尉迟恭 a party member.
	host.op_set_equipment({"args": [3, 7, 0, 4, 0, 1]})
	ok = _check(p.accessory == 75, "R_44 code 1 leaves the accessory in place") and ok
	SpecialFuncs.write_niuniu(78, 0)
	p.member_byte = 0xff
	p.accessory = -1
	host.op_set_equipment({"args": [3, 7, 0, 4, 0, 24]})
	ok = _check(p.accessory == 75 and SpecialFuncs.read_niuniu()[78] == 0, "non-party equip leaves the record alone") and ok
	p.member_byte = 0
	host.op_set_equipment({"args": [3, 7, 0, 4, 0, 24]})
	ok = _check(p.accessory == 75 and SpecialFuncs.read_niuniu()[78] == 1, "R_44 equips and registers 十三节钢鞭") and ok
	p.armor = 38
	host.op_set_equipment({"args": [3, 1, 0, 0xffff, 0, 24]})
	ok = _check(p.weapon == -1 and p.armor == 38 and p.accessory == -1, "town weapon code 1 removes only supplied slots") and ok

	p = Game.person(0)
	p.member_byte = 0
	p.level = 15
	SpecialFuncs.write_niuniu(26, 0)
	host.op_set_equipment({"args": [0, 25, 0, 0, 0, 0]})
	ok = _check(p.weapon == 23 and p.weapon_lvl == 3 and p.weapon_exp == 0, "R_00 equips 轩辕神枪 at its automatic level") and ok
	ok = _check(SpecialFuncs.read_niuniu()[26] == 1, "R_00 registers 轩辕神枪") and ok
	host.free()
	return ok


func _battle_rewards() -> bool:
	var ok := true
	var stage := RewardBattle.new()
	var saved_instant := Game.instant
	var sound_enabled := Settings.on(Settings.SE)
	Settings.set_bit(Settings.SE, false)
	stage.ui = RewardUI.new()
	stage.hud = BattleHUD.new()
	stage.view = BattleView.new()
	add_child(stage.view)
	stage.actions = BattleActions.new(stage)
	stage.vm = EexVM.new()
	stage.deploy.resize(115)
	stage.deployment.op_battle_init({})
	stage.deploy[15] = {"person": 3, "flags": 2}
	Game.person(3).accessory = 75
	stage.deployment.op_battle_equipment({"args": [3, 7, 0, 4, 0, 1]})
	var d: Dictionary = stage.deploy[15]
	ok = _check(d.acc == 1 and Game.person(3).accessory == 75, "S_52 op 0x48 stages accessory code 1 for deployment") and ok

	Mem.w8(Addr.SCENE_MODE, 3)
	Mem.w32(Skills.MAP_NO, 0)
	var actor := _active_unit(0, 0, Vector2i(3, 7))
	var friend := _active_unit(15, 3, Vector2i(4, 7))
	var enemy := _active_unit(35, 4, Vector2i(5, 7))
	stage.units = [actor, friend, enemy]
	stage.current_unit = actor
	stage.op_set_equipment({"args": [3, 0, 0, 1, 0, 1]})
	ok = _check(friend.person.armor == -1 and friend.person.accessory == -1, "battle op 0x3e removes each slot with code 1") and ok
	var reward := {"args": [98, 0xffff, 1, 0x403]}     # S_00, 麻叔谋撤退确认
	Game.instant = false
	var count := Game.stack_count(98)
	await stage.op_get_item(reward)
	ok = _check(stage.icon_cells.is_empty() and Game.stack_count(98) == count + 1, "unset 0x403 skips only the animation") and ok

	Game.instant = true
	await stage.actions.strikes(friend, enemy)
	await stage.actions.strikes(enemy, friend)
	ok = _check(stage.combat_actor_pid == friend.pid, "friendly strike records its attacker and enemy strike leaves it in place") and ok
	Game.instant = false
	await stage.op_get_item(reward)
	ok = _check(_only_shown_at(stage, friend.pos), "0x403 reward icon rises over the recorded attacker") and ok
	await stage.op_get_item({"args": [98, 0xffff, 1, 0x402]})
	ok = _check(_only_shown_at(stage, actor.pos), "0x402 reward icon rises over the acting unit") and ok

	Game.instant = true
	await stage.actions.cast(enemy, 39, enemy.pos)
	Game.instant = false
	await stage.op_get_item(reward)
	ok = _check(_only_shown_at(stage, enemy.pos), "0x403 follows the strategy caster even in an enemy slot") and ok
	enemy.hp = 0
	await stage.op_get_item(reward)
	ok = _check(stage.icon_cells.is_empty(), "0x403 skips an off-field or dead actor") and ok
	Game.instant = true
	await stage.phase_fx._phase_skills(friend)
	Game.instant = false
	await stage.op_get_item(reward)
	ok = _check(_only_shown_at(stage, friend.pos), "phase-start strategy setup also records its unit") and ok
	ok = _check(Game.stack_count(98) == count + 6 and stage.ui.messages.size() == 6, "all six rewards still reach the warehouse") and ok

	var saved := stage.save_state()
	stage.combat_actor_pid = -1
	stage.restore_state(saved)
	stage._apply_restore()
	ok = _check(stage.combat_actor_pid == friend.pid, "battle restore retains the recorded actor") and ok
	saved.erase("combat_actor_pid")
	stage.restore_state(saved)
	stage._apply_restore()
	ok = _check(stage.combat_actor_pid == -1, "earlier saves default to an unset combat actor") and ok

	stage.ui.free()
	stage.hud.free()
	stage.view.free()
	stage.free()
	Game.instant = saved_instant
	Settings.set_bit(Settings.SE, sound_enabled)
	return ok


func _active_unit(slot: int, pid: int, pos: Vector2i) -> BUnit:
	var u := BUnit.at(slot)
	u.clear(slot)
	u.pid = pid
	u.pos = pos
	u.state = BUnit.STATE_ON_MAP
	u.hp = 2000
	u.mp = 100
	return u


func _only_shown_at(stage: RewardBattle, pos: Vector2i) -> bool:
	var good := stage.icon_cells.size() == 9 and stage.icon_cells.all(func(cell: Vector2i) -> bool: return cell == pos)
	stage.icon_cells.clear()
	return good
