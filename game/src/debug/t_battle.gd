extends Node
## Battle rules the scripts can see (docs/mod_patches.md group 1): EV[10] and the removal of fallen units after a
## command (0x44cc03), the 暗杀 countdown, fire (op 0x21) and its undo (op 0x58 alt ≠ 0), script attr 8, op 0x3b
## in a battle, the AI's score for the extra targets of an area attack (0x438d96), the default defeat (op 0x43,
## 0x44c74d), the 史录 write rules. Prints "t_battle: PASS".

var _ok := true


class RetreatVM extends EexVM:
	var observed_states: Array[int] = []

	func _call(ins: Dictionary) -> Variant:
		if ins["name"] in ["unit_status", "dialog"]:
			observed_states.append(host.unit_by_pid(111).state)
		return await super._call(ins)


func _check(ok: bool, what: String) -> void:
	if not ok:
		_ok = false
		print("t_battle: FAIL ", what)


func _unit(slot: int, pid: int, colour: int, pos: Vector2i) -> BUnit:
	var u := BUnit.at(slot)
	u.clear(slot)
	u.pid = pid
	u.colour = colour
	u.mode = 7 if slot < 15 else 1
	u.state = BUnit.STATE_ON_MAP
	u.pos = pos
	u.hp = u.max_hp()
	u.mp = u.max_mp()
	return u


func _ins(name: String, args: Array, op := 0x40) -> Dictionary:
	return {"op": op, "name": name, "args": args}


func _sec(title: String, conds: Array, body: Array) -> Dictionary:
	return {"title": title, "conditions": conds + [_ins("end", [], 0)], "body": body + [_ins("end", [], 0)]}


func _event_opcodes(st: BattleStage) -> void:
	var story := ScriptHost.new()
	for host in [story, st]:
		_check(not host.op_test_attr(_ins("test_attr", [59, 9, Game.person(59).level, 2], 0x36)),
				"op 0x36 rejects level comparisons")
		_check(host.op_test_attr(_ins("test_attr", [59, 6, Game.person(59).mp_base, 2], 0x36)),
				"op 0x36 accepts base MP comparisons")
		for item in [0x56, 0x57, 0x67, 0x68]:
			var test := _ins("test_attr", [item, 15, Game.stack_count(item), 2], 0x36)
			_check(host.op_test_attr(test) == (item >= 0x57 and item <= 0x67),
					"op 0x36 consumable range, item %02x" % item)
	_check(story.op_test_attr(_ins("test_attr", [59, 7, 0xff, 2], 0x36)),
			"op 0x36 in story mode compares HP against the missing slot value")
	story.free()
	var current := _unit(42, 0x57, 2, Vector2i(8, 3))
	var old_current := st.current_unit
	st.current_unit = current
	for selector in [0x400, 0x401, 0x402]:
		_check(st.op_test_attr(_ins("test_attr", [selector, 15, Game.stack_count(current.pid), 2], 0x36)),
				"op 0x36 resolves current unit selector %03x before the consumable range check" % selector)
	var first := _unit(34, current.pid, 2, Vector2i(7, 3))
	first.state = BUnit.STATE_HIDDEN
	_check(not st.op_test_attr(_ins("test_attr", [0x400, 15, Game.stack_count(current.pid), 2], 0x36)),
			"op 0x36 current selector checks the first nonempty PID match is on the map")
	first.clear(34)
	st.current_unit = old_current
	current.clear(42)
	var old6 := Mem.r8(Mem.GS + 6)
	var old7 := Mem.r8(Mem.GS + 7)
	Mem.w8(Mem.GS + 7, 13)
	await st.op_set_resource(_ins("set_resource", [1, 0, 3], 0x3a))
	_check(Mem.r8(Mem.GS + 6) == 3 and Mem.r8(Mem.GS + 7) == 13
			and st.op_test_resource(_ins("test_resource", [1, 6, 2], 0x37)),
			"op 0x37 kind 1 reads the halved GS+7 byte; op 0x3a writes GS+6")
	Mem.w8(Mem.GS + 6, old6)
	Mem.w8(Mem.GS + 7, old7)

	var vm := RetreatVM.new()
	vm.host = st
	vm.handlers = st.op_handlers()
	if not vm.load_script("S_41"):
		_check(false, "load S_41 for op 0x38")
		return
	var hidden := _unit(43, 59, 2, Vector2i(7, 4))
	hidden.state = BUnit.STATE_HIDDEN
	hidden.hp = 20
	var empty := _unit(42, hidden.pid, 2, Vector2i(8, 3))
	empty.state = BUnit.STATE_NONE
	empty.hp = 40
	_check(st.op_test_attr(_ins("test_attr", [hidden.pid, 7, 20, 2], 0x36)),
			"op 0x36 HP test skips the earlier state-0 slot with the same PID")
	Mem.w8(Addr.SCENE_MODE, 2)
	_check(st.op_test_attr(_ins("test_attr", [hidden.pid, 7, 0xff, 2], 0x36)),
			"op 0x36 outside battlefield mode ignores deployed units")
	Mem.w8(Addr.SCENE_MODE, 3)
	var deaths: Array[BUnit] = []
	var on_death := func(u: BUnit) -> void: deaths.append(u)
	st.unit_died.connect(on_death)
	Mem.set_ev(10, 0)
	Mem.set_ev(100, hidden.pid)
	await vm._run([vm.sections(1)[0]["body"][2593]], 1, 0, 0)
	_check(empty.hp == 40 and hidden.state == BUnit.STATE_HIDDEN and hidden.hp == 0
			and Mem.ev(10) == 1 and deaths.is_empty(),
			"S_41 op 0x38 signals lethal HP and leaves the hidden target in place")
	_check(await vm._test(vm.sections(1)[44]["conditions"][1]) == 1,
			"S_41 retreat section observes EV[10] after a hidden target falls")
	hidden.state = BUnit.STATE_ON_MAP
	hidden.hp = 20
	Mem.set_ev(10, 0)
	await vm._run([vm.sections(1)[0]["body"][2593]], 1, 0, 0)
	_check(hidden.state == 3 and hidden.hp == 0 and Mem.ev(10) == 1 and deaths == [st.units[43]],
			"S_41 op 0x38 removes the same target when it is on the map")
	deaths.clear()
	hidden.hp = 20
	Mem.set_ev(500, 0)
	Mem.set_ev(10, 0)
	await st.op_data_transfer({"args": [500, 1, hidden.pid, 33]})
	_check(empty.hp == 0 and hidden.hp == 20 and Mem.ev(10) == 1 and deaths.is_empty(),
			"op 0x78 writes and checks the first matching raw PID, including a state-0 slot")
	empty.clear(42)

	if vm.load_script("S_11"):
		var target := _unit(44, 111, 2, Vector2i(8, 4))
		target.hp = 20
		st.refresh_units()
		var old_instant := Game.instant
		Game.instant = false
		Mem.set_ev(6, 0)
		Mem.set_ev(10, 0)
		var sequence: Array = vm.sections(1)[9]["body"].slice(300, 303)
		var sounds: Array[String] = []
		var on_sound := func(sound: String) -> void: sounds.append(sound)
		Audio.se_played.connect(on_sound)
		await vm._run(sequence, 1, 9, 0)
		Audio.se_played.disconnect(on_sound)
		_check("se16" in sounds, "S_11 op 0x78 plays the on-map retreat animation")
		_check(target.state == 3 and target.hp == 0 and Mem.ev(10) == 1 and deaths == [st.units[44]]
				and vm.observed_states == [3, 3], "S_11 status and dialog run after the op 0x78 retreat")
		Game.instant = old_instant
		target.clear(44)
	else:
		_check(false, "load S_11 for op 0x78")
	st.unit_died.disconnect(on_death)
	hidden.clear(43)


## 0x44c601: a checkpoint polls until every qualifying section has run; op 0x0c in a one-section scene keeps the
## scene (0x4105a8 status 8 → 5); 0x45965d: a battle line needs the speaker's unit on the map.
func _script_flow(st: BattleStage) -> void:
	var old_vm: EexVM = st.vm
	var vm := EexVM.new()
	vm.host = st
	vm.data = {"scenes": [{"sections": []}, {"sections": [
		_sec("A", [_ins("test_flags", [[], [901]])], [_ins("set_flag", [901, 1])]),
		_sec("B", [_ins("test_flags", [[], [902]])], [_ins("set_flag", [902, 1])]),
		_sec("C", [_ins("test_flags", [[903], []])], [_ins("set_flag", [904, 1])])]}]}
	vm.active = true
	vm.scene = 1
	st.vm = vm
	for f in [901, 902, 903, 904]:
		Mem.set_flag(f, false)
	await st.checkpoint()
	_check(Mem.flag(901) and Mem.flag(902) and not Mem.flag(904), "one checkpoint runs both qualifying sections")
	# exit_section in a one-section scene: the scene stays and the section runs again at the next poll
	var vm2 := EexVM.new()
	vm2.host = st
	vm2.data = {"scenes": [{"sections": [_sec("draw", [], [_ins("int_var_op", [2, 600, 0, 0, 1]),
			_ins("exit_section", [], 0x0c), _ins("set_flag", [905, 1])])]}, {"sections": [_sec("next", [], [])]}]}
	vm2.active = true
	vm2.scene = 0
	Mem.set_ev(600, 0)
	Mem.set_flag(905, false)
	await vm2.poll()
	_check(vm2.scene == 0 and Mem.ev(600) == 1 and not Mem.flag(905), "exit_section keeps a one-section scene (%d)" % vm2.scene)
	await vm2.poll()
	_check(vm2.scene == 0 and Mem.ev(600) == 2, "and the next poll runs it again")
	st.vm = old_vm
	# battle lines: only with the speaker's unit on the map
	var sp := _unit(42, 306, 2, Vector2i(8, 8))
	_check(st.speaks_now(306), "speaker on the map talks")
	sp.state = 3
	_check(not st.speaks_now(306), "a removed speaker is silent")
	_check(not st.speaks_now(307), "a speaker without a unit is silent")


## 0x44ac28's banner texts; 0x44eec5: past the turn limit, the message, 管毅 (person 0) leaves, game over.
func _turn_end(st: BattleStage) -> void:
	st.turn_limit = 20
	st.turn = 3
	_check(st.phase_banner_text(BattleStage.PH_PLAYER) == "我军阶段\n第 3回合", "player banner %s" % st.phase_banner_text(0))
	st.turn = 20
	_check(st.phase_banner_text(BattleStage.PH_PLAYER) == "我军阶段\n最终回合", "last round banner")
	_check(st.phase_banner_text(BattleStage.PH_ENEMY) == "敌军阶段", "enemy banner")
	var gs := GDScript.new()
	gs.source_code = "extends Node\nvar ui\nvar stage\nvar overs = 0\nfunc game_over():\n\tovers += 1\n"
	gs.reload()
	var m := Node.new()
	m.set_script(gs)
	m.set("ui", st.ui)
	var old_main = Game.main
	Game.main = m
	add_child(m)
	var msgs: Array[String] = []
	var on_msg := func(t: String) -> void: msgs.append(t)
	st.ui.popup_shown.connect(on_msg)
	var other := _unit(0, 5, 0, Vector2i(2, 9))
	var guan := _unit(3, 0, 0, Vector2i(3, 9))
	var old_vm: EexVM = st.vm
	st.vm = EexVM.new()
	st.vm.host = st
	await st._time_over()
	_check(msgs == ["因为战斗时间过长，撤退。"], "time-over message %s" % [msgs])
	_check(guan.state == 3 and other.state == BUnit.STATE_ON_MAP, "管毅 leaves, the others stay")
	_check(st.battle_over and m.get("overs") == 1, "the game is over")
	st.ui.popup_shown.disconnect(on_msg)
	st.vm = old_vm
	st.battle_over = false
	Game.main = old_main
	m.queue_free()


## 部队情报一览: two clicks on a row while the map pans to the unit give one 武将情报 window (0x47ade4 refreshes
## the original's single window).
func _unit_list_double(st: BattleStage) -> void:
	var was := [Game.instant, Game.auto_input]
	Game.instant = false
	Game.auto_input = false
	for u in st.units:
		if u.slot >= 35:
			u.clear(u.slot)
	var far := _unit(36, 310, 2, Vector2i(st.view.map_w - 2, st.view.map_h - 2))
	st.refresh_units()
	await st.view.center_on(Vector2i(0, 0))
	UnitListWindow.open(st.ui, st)
	var w: UnitListWindow = null
	for k in 30:
		await get_tree().process_frame
		for c in st.ui.find_children("*", "", true, false):
			if c is UnitListWindow:
				w = c
		if w:
			break
	_check(w != null, "the unit list opens")
	if w:
		w._on_hit(["side", 2])
		w._on_hit(["list", 0])
		await get_tree().process_frame
		w._on_hit(["list", 0])
		# the windows are modal: a second one would come up when the first closes, so close each and count them all
		var seen := {}
		for k in 200:
			await get_tree().process_frame
			for c in st.ui.find_children("*", "", true, false):
				if c is InfoWindow and not seen.has(c.get_instance_id()):
					seen[c.get_instance_id()] = true
					c.close()
		_check(seen.size() == 1, "one 武将情报 window after two clicks during the pan (%d)" % seen.size())
		w.close()
		await get_tree().process_frame
	far.clear(far.slot)
	Game.instant = was[0]
	Game.auto_input = was[1]


## An effect animation plays SE 100 + its id at its first record (Xben 9: id 25 → se_m_25), once.
## The change box (0x450984 / 0x450036): placement by 0x44fc4b, the 5 steps of a quarter rounded toward 0, the
## player's EXP capped at 100, then gone; nothing when every change is 0.
func _gauge(st: BattleStage) -> void:
	for u in st.units:
		u.clear(u.slot)
	st.view.camera.position = Vector2.ZERO
	var a := _unit(0, 2, 0, Vector2i(2, 2))
	var e := _unit(35, 300, 2, Vector2i(3, 2))
	a.person.exp = 90
	var hx := int(st.view.view_size().x) / 96
	_check(hx > 4, "view wide enough (%d)" % hx)
	_check(st.hud.gauge_rect(a, null, 3) == Rect2(Vector2(3, 2) * 48, Vector2(192, 144)), "right of a unit in the left half")
	# e is under that box: the box goes left of a (no room: x 2 < 4), then down a row at a time past e's row
	_check(st.hud.gauge_rect(a, e, 3).position == Vector2(3, 3) * 48, "moved off the other unit: %s" % st.hud.gauge_rect(a, e, 3))
	var far := _unit(1, 3, 0, Vector2i(hx + 2, 2))
	_check(st.hud.gauge_rect(far, null, 2).position.x == (hx + 2 - 4) * 48, "left of a unit in the right half")
	_check(BattleHUD._trunc4(-7) == -1 and BattleHUD._trunc4(7) == 1 and BattleHUD._trunc4(-3) == 0, "quarter toward 0")
	Game.instant = false
	var hp0 := a.hp
	var done := [false]
	var run := func():
		await st.hud.gauge(a, e, 40, 0, 30, 0, 0, false)
		done[0] = true
	run.call()
	await get_tree().process_frame
	_check(not st.hud._gauge.is_empty() and st.hud._gauge["player"] and int(st.hud._gauge["hp"]) == hp0, "shown at the current HP")
	while not done[0]:
		await get_tree().process_frame
		if not st.hud._gauge.is_empty():
			_check(int(st.hud._gauge["exp"]) <= 100, "EXP shown at most 100 (%d)" % int(st.hud._gauge["exp"]))
	_check(st.hud._gauge.is_empty() and a.hp == hp0, "gone after the hold; the caller applies the change")
	var t0 := Time.get_ticks_msec()
	await st.hud.gauge(a, null, 0, 0, 0, 0, 0, true)
	_check(Time.get_ticks_msec() - t0 < 30 and st.hud._gauge.is_empty(), "nothing for no change")
	Game.instant = true
	for u in st.units:
		u.clear(u.slot)
	# the weather pane (0x44a2fc): a frame of the 216 × 50 picture each 500 ms, at the top right
	var vis := st.hud.visible
	st.hud.visible = true
	var f0 := st.hud.weather_frame
	st.hud._process(0.3)
	st.hud._process(0.3)
	_check(st.hud.weather_frame == (f0 + 1) & 3, "weather pane: one frame per 0.5 s")
	_check(st.hud.weather_rect(Vector2(640, 480)) == Rect2(640 - 222, 6, 216, 50), "at the top right")
	st.hud.visible = vis
	await _bazhen_fx(st)


## 八阵 (0x4214bf → 0x421ce5): after its MCALL, each outcome's Xben effect in the order of the codes, on all the
## targets that drew it at once; the outcomes are drawn before the animation.
func _bazhen_fx(st: BattleStage) -> void:
	for u in st.units:
		u.clear(u.slot)
	var ts: Array[BUnit] = [_unit(1, 2, 0, Vector2i(5, 5)), _unit(2, 3, 0, Vector2i(6, 5)), _unit(3, 4, 0, Vector2i(5, 6))]
	ts[0].extra["random_roll"] = {"k": 6, "amount": 0}
	ts[1].extra["random_roll"] = {"k": 1, "amount": 0}
	ts[2].extra["random_roll"] = {"k": 6, "amount": 0}
	var seen := []
	var watch := func(n: Node) -> void:
		if n is EffectPlayer:
			seen.append([(n as EffectPlayer).file, (n as EffectPlayer).number, st.view.cell_at(n.position)])
	st.view.fx_layer.child_entered_tree.connect(watch)
	Game.instant = false
	await st.actions._play_strategy_effect(38, ts[0].pos, ts)
	Game.instant = true
	st.view.fx_layer.child_entered_tree.disconnect(watch)
	_check(seen.size() == 4 and seen[0][0] == "mcall" and seen[1] == ["xben", 0x19, ts[1].pos]
			and seen[2][1] == 0x11 and seen[3][1] == 0x11, "八阵: MCALL, then 混乱's effect, then the 0xaf one on both: %s" % [seen])
	var r: Dictionary = ts[1].extra["random_roll"]
	_check(r["k"] == 1, "the drawn outcome is kept for the apply step")
	for u in st.units:
		u.clear(u.slot)


func _effect_sound() -> void:
	var ses: Array[String] = []
	var on_se := func(n: String) -> void: ses.append(n)
	Audio.se_played.connect(on_se)
	var e := EffectPlayer.create("xben", 9)
	add_child(e)
	await e.done
	Audio.se_played.disconnect(on_se)
	_check(ses == ["se_m_25"], "Xben 9 plays se_m_25 once: %s" % [ses])


func run() -> void:
	Game.new_game_state()
	Game.autoplay = true          # no waiting for clicks or animations
	var ui := GameUI.new()
	var gs := GDScript.new()      # stand-in for main.gd (ScriptHost reads Game.main.ui)
	gs.source_code = "extends Node\nvar ui\nvar stage\n"
	gs.reload()
	var m := Node.new()
	m.set_script(gs)
	var old_main = Game.main
	Game.main = m
	add_child(m)
	m.set("ui", ui)
	add_child(ui)
	var st := BattleStage.new()
	m.set("stage", st)
	add_child(st)
	await get_tree().process_frame

	# ---- scene mode: a battle file counts as a battle only from change_scene 3 on (0x40b922)
	Mem.w8(0x4ac63c, 2)
	_check(not st.in_battle(), "story mode before the battlefield")
	Mem.set_ev(10, 15)
	await st.op_change_scene({"args": [3, 0xffff, 0xffff, 0xffff, 0]})
	_check(st.in_battle(), "battle mode after change_scene 3")
	_check(Mem.ev(10) == 0, "EV[10] = 0 at battle start (0x44ccc8)")
	# the minimap is a window above the map and the HUD, under the dialogue, menus and message boxes
	st.minimap.open()
	_check(st.minimap.visible and st.minimap.get_index() > st.hud.get_index() and st.minimap.get_index() < ui.dialog.get_index()
			and st.minimap.get_index() < ui.menu.get_index(), "minimap layer %d (HUD %d, dialogue %d)" % [st.minimap.get_index(),
			st.hud.get_index(), ui.dialog.get_index()])
	st.minimap.open()
	_check(st.minimap.get_index() == ui.dialog.get_index() - 1, "opening it again keeps it under the dialogue")
	st.minimap.visible = false

	# ---- op 0x21: mode 0 sets fire (terrain 0x1a, mark 0), mode 1 puts it out
	var c := Vector2i(5, 5)
	var t0 := st.view.terrain_at(c)
	await st.field_ops.op_map_mark({"args": [c.x, c.y, 0, 0, 0]})
	_check(st.view.terrain_at(c) == 0x1a and st.view.marks.has(c), "op 0x21 mode 0 sets fire")
	await st.field_ops.op_map_mark({"args": [c.x, c.y, 1, 0, 0]})
	_check(st.view.terrain_at(c) == t0 and not st.view.marks.has(c), "op 0x21 mode 1 puts it out")
	_check(st.terrain_changes.is_empty(), "the record is freed")
	# ---- op 0x58 alt ≠ 0: undo of the recorded (x, y, patch) change; with scroll and no record the terrain stays
	var c2 := Vector2i(6, 6)
	var t2 := st.view.terrain_at(c2)
	await st.field_ops.op_op_58({"args": [2, 0, 0x1a, c2.x, c2.y, 0, 0]})
	_check(st.view.terrain_at(c2) == 0x1a, "op 0x58 alt 0 changes the terrain")
	await st.field_ops.op_op_58({"args": [2, 1, 0, c2.x, c2.y, 1, 1]})
	_check(st.view.terrain_at(c2) == t2 and not st.view.marks.has(c2), "op 0x58 alt 1 undoes it")
	var c3 := Vector2i(7, 7)
	await st.field_ops.op_op_58({"args": [2, 1, 3, c3.x, c3.y, 1, 1]})
	_check(st.view.terrain_at(c3) == 3, "op 0x58 alt 1 with nothing recorded keeps the written terrain")

	# ---- a unit that falls in a command stays at HP 0 until remove_dead (0x44cc03); EV[10] = 1
	var a := _unit(0, 0, 0, Vector2i(2, 2))
	var d := _unit(35, 300, 2, Vector2i(3, 2))
	Mem.set_ev(10, 0)
	var ses: Array[String] = []
	var on_se := func(n: String) -> void: ses.append(n)
	Audio.se_played.connect(on_se)
	await st.actions.unit_fell(d)
	_check(Mem.ev(10) == 1, "EV[10] = 1 when a unit falls")
	_check(ses.is_empty(), "nothing is played when a unit falls (%s)" % [ses])
	_check(d.state == BUnit.STATE_ON_MAP and d.hp == 0 and not d.active(), "fallen unit waits on the map")
	await st.remove_dead()
	_check(d.state == 3, "remove_dead takes it off the map")
	Audio.se_played.disconnect(on_se)
	# a script kill (0x4121b0) removes at once
	var e := _unit(36, 301, 2, Vector2i(4, 2))
	Mem.set_ev(10, 0)
	await st.actions.unit_defeated(e)
	_check(e.state == 3 and Mem.ev(10) == 1, "script kill: removed at once, EV[10] = 1")
	# op 0x78 writing field 33 (unit HP) runs 0x4d678c: HP 0 or less (signed) is a script kill, a read is not
	var f := _unit(39, 303, 2, Vector2i(4, 4))
	Mem.set_ev(10, 0)
	Mem.set_ev(500, 0)
	await st.op_data_transfer({"args": [500, 0, 303, 33]})
	_check(f.state == BUnit.STATE_ON_MAP and Mem.ev(10) == 0, "op 0x78 read of field 33 changes nothing")
	Mem.set_ev(500, 0)
	await st.op_data_transfer({"args": [500, 1, 303, 33]})
	_check(f.state == 3 and Mem.ev(10) == 1, "op 0x78 HP 0 write: removed, EV[10] = 1 (state %d)" % f.state)
	var f2 := _unit(40, 304, 2, Vector2i(5, 4))
	Mem.set_ev(10, 0)
	Mem.set_ev(500, -5)
	await st.op_data_transfer({"args": [500, 1, 304, 33]})
	_check(f2.state == 3 and Mem.ev(10) == 1, "op 0x78 negative HP write: removed")
	var f3 := _unit(41, 305, 2, Vector2i(6, 4))
	Mem.set_ev(10, 0)
	Mem.set_ev(500, 7)
	await st.op_data_transfer({"args": [500, 1, 305, 33]})
	_check(f3.state == BUnit.STATE_ON_MAP and f3.hp == 7 and Mem.ev(10) == 0, "op 0x78 HP 7 write: stays")
	await _event_opcodes(st)
	await _script_flow(st)
	await _turn_end(st)
	await _effect_sound()
	await _unit_list_double(st)
	await _gauge(st)
	_check(Game.item_picture(92) == Assets.tex("gfx/icons/items/large/092.png") and int(Game.item(92).get("icon")) == 94
			and Game.item_picture(54) == Assets.tex("gfx/effects/items32/054.png"), "battle item pictures by item id (Yoyo)")
	# AIAct resets EV[10] (0x43ad2b)
	await st.ai.act(_unit(37, 302, 2, Vector2i(9, 9)))
	_check(Mem.ev(10) == 0, "AIAct start resets EV[10]")

	# ---- 暗杀 countdown (0x40937f): two phase starts, then HP 1 and EV[10] = 1
	var tg := _unit(38, 303, 2, Vector2i(10, 2))
	Mem.w8(BattleStage.ASSASSIN_MARK + 38, 2)
	Mem.w8(BattleStage.ASSASSIN_LINK + 38, 0)
	Mem.set_ev(10, 0)
	await st.phase_fx._assassination_countdown(35, 115)
	_check(Mem.r8(BattleStage.ASSASSIN_MARK + 38) == 1 and tg.hp == tg.max_hp(), "first phase start: mark 1")
	await st.phase_fx._assassination_countdown(35, 115)
	_check(tg.hp == 1 and Mem.ev(10) == 1 and Mem.r8(BattleStage.ASSASSIN_LINK + 38) == 0xff, "second: HP 1, EV[10]")
	_check(tg.state == BUnit.STATE_ON_MAP, "the assassinated unit stays (the scripts retreat officers)")
	# the assassin leaving cancels its marks (0x4dbff3)
	var tg2 := _unit(39, 304, 2, Vector2i(11, 2))
	Mem.w8(BattleStage.ASSASSIN_MARK + 39, 1)
	Mem.w8(BattleStage.ASSASSIN_LINK + 39, 1)
	var killer := _unit(1, 1, 0, Vector2i(12, 2))
	await st.unit_ops.remove_unit(killer, true)
	_check(Mem.r8(BattleStage.ASSASSIN_LINK + 39) == 0xff, "assassin gone: mark cancelled")
	await st.phase_fx._assassination_countdown(35, 115)
	_check(tg2.hp == tg2.max_hp(), "a cancelled mark does nothing")

	# ---- script attr 8 = battle-unit MP (mod 0x406f01 / 0x406fc0)
	var mu := _unit(2, 2, 0, Vector2i(13, 2))
	await BattleAttrs.set_attr(st, 2, 8, 0, 3)
	_check(mu.mp == mini(3, mu.max_mp()), "attr 8 op 0 sets MP")
	await BattleAttrs.set_attr(st, 2, 8, 1, 500)
	_check(mu.mp == mu.max_mp(), "attr 8 op 1 adds, capped")
	await BattleAttrs.set_attr(st, 2, 8, 2, 1)
	_check(mu.mp == 0 and BattleAttrs.get_attr(st, 2, 8) == 0, "attr 8 op 2 → 0, reads as 0")

	# ---- op 0x3b does nothing in a battle (0x4149be)
	var pid := 140
	Mem.w8(Game.person(pid).base + 0x2a, 0xff)
	await st.op_join({"args": [pid, 1, 0]})
	_check(not Game.is_member(pid), "join ignored in a battle")
	Mem.w8(0x4ac63c, 2)
	await st.op_join({"args": [pid, 1, 0]})
	_check(Game.is_member(pid), "join works outside the battlefield")
	Mem.w8(0x4ac63c, 3)

	# ---- AI PhysScore (0x438a20 → 0x438d96): an area attack adds 10 / 4 per other unit hit, −4 when none
	var base := Vector2i(3, st.view.map_h - 4)
	Game.person(50).cls = 0                # 游侠: counters only on the 4 cells beside it
	var at := _unit(5, 50, 0, base)
	var nb := _unit(6, 51, 0, base + Vector2i(0, 1))
	var ua: BUnit = null
	Game.person(306).cls = 17              # 无影剑: range 3..5, area code 1 (the target's 4 neighbours)
	for off in [Vector2i(-3, 0), Vector2i(0, -3), Vector2i(3, 0)]:
		var cand := _unit(40, 306, 2, base + off)
		if st.actions.can_attack(cand, at) and not st.actions.can_attack(at, cand, at.pos):
			ua = cand
			break
	_check(ua != null, "a cell to attack from without a counter")
	if ua:
		st.ai.u = ua
		_check(st.actions.area_code(ua) == 1, "class 17 has area code 1")
		var code := Mem.r8(0x409191 + 17)
		Mem.w8(0x409191 + 17, 0)
		var s0 := st.ai._phys_score(at, ua.pos)
		Mem.w8(0x409191 + 17, code)
		var dn := Rules.calc_damage(ua, nb, st.view.terrain_at(ua.pos), st.view.terrain_at(nb.pos), false, 0)
		var bonus := 10 if dn >= nb.hp else (4 if dn * 10 / maxi(nb.max_hp(), 1) >= 1 else 0)
		_check(st.ai._phys_score(at, ua.pos) == s0 + bonus, "the neighbour adds %d" % bonus)
		nb.state = 0
		BUnit.gen += 1
		_check(st.ai._phys_score(at, ua.pos) == (s0 - 4 if s0 > 4 else 0), "nobody else hit: −4")
		ua.state = 0
	at.state = 0
	BUnit.gen += 1
	await _strat_scores(st)

	# ---- op 0x43 (0x44c74d): with 管毅 in unit 0, units 0..15 in state 1 / 2 count, whatever their HP
	for i in 115:
		BUnit.at(i).clear(i)
	BUnit.gen += 1
	st.field_ready = true
	st.turn_limit = 0
	st.leader_pid = -1
	var g := _unit(0, 0, 0, Vector2i(2, 2))
	g.state = 0                                # S_11 opens with our side not yet on the field
	var al := _unit(15, 474, 1, Vector2i(4, 2))
	_check(not st.op_test_event6({}), "an ally in slot 15 keeps the battle going")
	al.state = 0
	_check(st.op_test_event6({}), "nobody in units 0..15: lost")
	g.state = BUnit.STATE_HIDDEN
	g.hp = 0
	_check(not st.op_test_event6({}), "a hidden unit counts, whatever its HP")
	al.state = 3
	st.leader_pid = 474
	_check(st.op_test_event6({}), "the protected leader in state 3: lost")
	st.leader_pid = -1
	g.pid = 2                                  # unit 0 is not 管毅: colour-0 units on the map count
	_check(st.op_test_event6({}), "no colour-0 unit on the map: lost")
	_unit(40, 5, 0, Vector2i(6, 2))
	_check(not st.op_test_event6({}), "a colour-0 unit in any slot keeps it going")
	# op 0x42 (0x44c658): the boss among units 35..115 in state 3 / 4, or no enemy colour on the map
	var en := _unit(36, 310, 2, Vector2i(8, 2))
	st.boss_pid = 311
	_check(not st.op_test_event5({}), "a boss not on the field is no victory")
	var bo := _unit(37, 311, 2, Vector2i(9, 2))
	bo.hp = 0
	_check(not st.op_test_event5({}), "a boss at HP 0 still on the map is no victory yet")
	bo.state = 3
	_check(st.op_test_event5({}), "the boss removed: victory")
	st.boss_pid = -1
	en.state = BUnit.STATE_HIDDEN
	_check(st.op_test_event5({}), "only hidden enemies left: victory")
	for i in 115:
		BUnit.at(i).clear(i)
	BUnit.gen += 1

	# ---- a battle save restored: the cell → unit caches see the units where the save has them
	var ru := _unit(0, 0, 0, Vector2i(4, 4))
	var snap := Mem.snapshot()
	ru.pos = Vector2i(8, 8)
	_check(Skills.unit_in_cell(Vector2i(8, 8)) != null and st.unit_at(Vector2i(8, 8)) != null, "the caches see the move")
	Mem.restore(snap)
	if st.vm == null:
		st.vm = EexVM.new()
	ui.meter.visible = true            # a battle save loaded from a town: the town's resource meter goes
	st.restore_state({"kind": "battle", "scene": 1, "turn": 1, "field_ready": true, "map": st.map_id})
	st._apply_restore()
	_check(not ui.meter.visible, "a restored battle hides the town's resource meter")
	_check(Skills.unit_in_cell(Vector2i(8, 8)) == null and Skills.unit_in_cell(Vector2i(4, 4)) != null,
			"Skills.unit_in_cell after a restore")
	_check(st.unit_at(Vector2i(8, 8)) == null and st.unit_at(Vector2i(4, 4)) != null, "unit_at after a restore")
	for i in 115:
		BUnit.at(i).clear(i)
	BUnit.gen += 1

	# ---- 史录 (0x413adc / 0x4d1679)
	Game.history.clear()
	Game.add_history(1, "12甲")
	Game.add_history(1, "12甲")
	_check(Game.history.size() == 2, "appends are not de-duplicated")
	Game.add_history(0xff, "12乙")
	_check(str(Game.history[0]["text"]) == "乙" and int(Game.history[0]["cat"]) == 1, "0xff replaces the first match")
	Game.add_history(0xff, "13丙")
	_check(Game.history.size() == 2, "0xff without a match adds nothing")
	Game.add_history(0xff, "12")
	_check(Game.history.size() == 1 and str(Game.history[0]["text"]) == "甲", "0xff with only the number deletes")

	Game.main = old_main
	print("t_battle: PASS" if _ok else "t_battle: FAILED")


## AI StratScore (0x4395ae) and BestStrategy (0x4391dc): +10 on U's own AI target, the extra terms only for a target
## the strategy does not kill, 陷阱 adjacent on 8 neighbours (0x45afca), 开导 12 with person effect 0x40 (0x407a09).
func _strat_scores(st: BattleStage) -> void:
	for i in 115:
		BUnit.at(i).clear(i)
	BUnit.gen += 1
	var c0 := Vector2i(5, 5)
	var ub := _unit(40, 306, 2, c0)
	ub.mp = ub.max_mp()
	st.ai.u = ub
	var cells := Shapes.range_cells(int(Game.strategy(33).get("range", 0)), c0, st.view.map_w, st.view.map_h)
	var tp := _unit(5, 50, 0, cells[0])
	st.ai.usable_strats = [33] as Array[int]
	Mem.w8(ub.addr + 8, 0xff)
	var sc := mini(st.ai._strat_score(tp, 33, c0), 255)
	var r0: Array = st.ai._best_strategy(c0)
	_check(sc > 0 and r0[0] == sc and r0[1] == 33 and r0[2] != null and r0[2].slot == tp.slot,
			"BestStrategy scores the target (%s, %d)" % [r0, sc])
	Mem.w8(ub.addr + 8, tp.slot)
	var r1: Array = st.ai._best_strategy(c0)
	_check(r1[0] == sc + 10, "BestStrategy: +10 on U's own AI target (%s, %d)" % [r1, sc])
	Mem.w8(ub.addr + 8, 0xff)
	# 暗算 (20): +5 / +10 for a hurt U, but not on a kill
	ub.hp = 1
	tp.hp = 1
	_check(st.ai._strat_score(tp, 20, c0) == 76, "a kill scores 76 without 暗算's terms (%d)" % st.ai._strat_score(tp, 20, c0))
	tp.hp = tp.max_hp()
	var mh := tp.max_hp()
	var d20 := Rules.strat_damage(ub, tp, 20, true)
	if d20 < tp.hp:
		var b20 := 30 if d20 * 10 / mh >= 3 else (10 if d20 * 10 / mh >= 1 else 1)
		_check(st.ai._strat_score(tp, 20, c0) == b20 + 15, "暗算 by a wounded U: +5 +10 (%d)" % st.ai._strat_score(tp, 20, c0))
	ub.hp = ub.max_hp()
	# 陷阱 (35): +10 unless the target stands on one of U's 8 neighbours
	for off in [Vector2i(1, 1), Vector2i(1, 0), Vector2i(2, 0), Vector2i(2, 1)]:
		tp.pos = c0 + off
		var d35 := Rules.strat_damage(ub, tp, 35, true)
		var want := 76
		if d35 < tp.hp:
			want = (30 if d35 * 10 / mh >= 3 else (10 if d35 * 10 / mh >= 1 else 1)) + (0 if maxi(absi(off.x), absi(off.y)) == 1 else 10)
		_check(st.ai._strat_score(tp, 35, c0) == want, "陷阱 with the target at %s: %d, want %d" % [off, st.ai._strat_score(tp, 35, c0), want])
	# 开导 (44) on a target low on MP: family 9 → 1, a magic family or person effect 0x40 → 12, family 0 → 6
	var p := Game.person(50)
	var fam := tp.family()
	tp.mp = 0
	for pid in range(300, 500):            # a caster with MP enough for 开导
		ub.pid = pid
		if ub.max_mp() >= st.actions.strategy_mp(44):
			break
	ub.mp = ub.max_mp()
	var acc := p.accessory
	p.accessory = -1
	var plain := 1 if fam == 9 else (12 if fam in BattleAI.MAGIC_FAMILIES else (6 if fam == 0 else 0))
	_check(st.ai._strat_score(tp, 44, c0) == plain, "开导 without effect 0x40: %d" % st.ai._strat_score(tp, 44, c0))
	p.accessory = 90                        # 补气酒: item type 0x40
	_check(st.ai._strat_score(tp, 44, c0) == (1 if fam == 9 else 12), "开导 with person effect 0x40 scores 12")
	p.accessory = acc
	for i in 115:
		BUnit.at(i).clear(i)
	BUnit.gen += 1
