class_name BattleAttrs
extends RefCounted
## Attribute ids for EEX op 0x38 set_attr (0x412006, person attr 0x406d87/0x406f54):
## 0-4 battle stat words (攻击 防御 精神 爆发 士气, person +0x11..), 5 base MaxHP (+0x1c), 6 base MaxMP (+0x20),
## 7 battle-unit HP, 8 battle-unit MP (mod 0x406f01 / 0x406fc0: settable, reads as 0), 9 level, 10-14 raw abilities
## (武艺 统制 智谋 感知 胆魄), 15 stack count of item `person`.
## Op 0x36 tests the subset defined by PersonAttrs.can_test_attr. Person selectors 0x400..0x402 mean the current unit.

static func _pid(st: BattleStage, pid: int) -> int:
	if st.in_battle() and pid >= 0x400 and pid <= 0x402:
		# 0x45602b / 0x456079: look up the current person's first nonempty slot, then check it can act.
		if st.current_unit:
			var u := _unit(st, Mem.r32(st.current_unit.addr))
			if u and u.active():
				return Mem.r32(u.addr)
		return 0xffff
	return pid


## 0x477adc: the attribute opcodes use the first matching nonempty battle slot.
static func _unit(st: BattleStage, pid: int) -> BUnit:
	if st.in_battle():
		for u in st.units:
			if u.state != BUnit.STATE_NONE and Mem.r32(u.addr) == pid:
				return u
	return null


static func test_attr(st: BattleStage, pid: int, attr: int, value: int, mode: int) -> bool:
	pid = _pid(st, pid)
	return PersonAttrs.can_test_attr(pid, attr) and Game.compare(_get_attr(st, pid, attr), value, mode)


static func get_attr(st: BattleStage, pid: int, attr: int) -> int:
	return _get_attr(st, _pid(st, pid), attr)


static func _get_attr(st: BattleStage, pid: int, attr: int) -> int:
	if pid > 0x400:
		return -1
	if attr == 7:
		var u := _unit(st, pid)
		return u.hp if u else 0xff
	return PersonAttrs.get_attr(pid, attr)


static func set_attr(st: BattleStage, pid: int, attr: int, op: int, v: int) -> void:
	pid = _pid(st, pid)
	if pid == 0xffff or pid > 0x400 or attr > 15:
		return
	if attr == 8:
		# mod 0x4d67d0 / 0x406fc0: the person's battle-unit MP (no unit → nothing). Op 2 goes through SetStat
		# with max(GetStat(8) − v, 0) = 0, GetStat(8) being 0.
		var mu := _unit(st, pid)
		if mu == null:
			return
		match op:
			0: mu.mp = mini(v, mu.max_mp())
			1: mu.mp = mini(mu.mp + v, mu.max_mp())
			2: mu.mp = 0
		st.refresh_units()
		return
	if attr == 7:
		var u := _unit(st, pid)
		if u == null:
			return
		match op:
			0: u.hp = mini(v, u.max_hp())
			1: u.hp = mini(u.hp + v, u.max_hp())
			2: u.hp = maxi(u.hp - v, 0)
			_: return
		if u.hp <= 0 and u.state == BUnit.STATE_ON_MAP:
			u.extra["dying"] = true
		st.refresh_units()
		if u.hp <= 0:
			await st.actions.unit_defeated(u)
		return
	PersonAttrs.set_attr(pid, attr, op, v)
	st.refresh_units()
