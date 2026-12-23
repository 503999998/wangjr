extends RefCounted

const GRID_COLS: int = 32
const GRID_ROWS: int = 10
const BLUE_BASE_X: int = 0
const BLUE_MIN_X: int = 1
const BLUE_MAX_X: int = 14
const BLUE_SPAWN_X: int = 15
const RED_SPAWN_X: int = 16
const RED_MIN_X: int = 17
const RED_MAX_X: int = 30
const RED_BASE_X: int = 31

const START_GOLD: int = 320
const BASE_HP: int = 50
const MAX_BUILDING_LEVEL: int = 3


static func get_building_defs() -> Array[Dictionary]:
	return [
		{
			"id": "rapid",
			"name": "速射塔",
			"hotkey": "1",
			"cost": 18,
			"hp": 190.0,
			"color": Color("#22c55e"),
			"mode": "homing",
			"consumable": false,
			"range": 130.0,
			"dmg": 18.0,
			"cooldown": 0.42,
			"proj_speed": 460.0,
			"splash": 0.0,
			"slow_factor": 1.0,
			"slow_dur": 0.0,
			"poison_dps": 0.0,
			"poison_dur": 0.0,
			"reflect_dmg": 0.0,
			"desc": "高射速单体炮塔，擅长清理小兵、突击车与自爆车",
		},
		{
			"id": "cannon",
			"name": "范围炮",
			"hotkey": "2",
			"cost": 28,
			"hp": 220.0,
			"color": Color("#f97316"),
			"mode": "homing",
			"consumable": false,
			"range": 122.0,
			"dmg": 33.0,
			"cooldown": 1.15,
			"proj_speed": 330.0,
			"splash": 58.0,
			"slow_factor": 1.0,
			"slow_dur": 0.0,
			"poison_dps": 0.0,
			"poison_dur": 0.0,
			"reflect_dmg": 0.0,
			"desc": "范围爆破炮弹，擅长轰炸密集集群部队",
		},
		{
			"id": "frost",
			"name": "减速塔",
			"hotkey": "3",
			"cost": 22,
			"hp": 200.0,
			"color": Color("#38bdf8"),
			"mode": "homing",
			"consumable": false,
			"range": 118.0,
			"dmg": 11.0,
			"cooldown": 0.88,
			"proj_speed": 380.0,
			"splash": 44.0,
			"slow_factor": 0.50,
			"slow_dur": 2.2,
			"poison_dps": 0.0,
			"poison_dur": 0.0,
			"reflect_dmg": 0.0,
			"desc": "范围冰霜 50% 减速，拖延高速突击车与自爆车",
		},
		{
			"id": "poison",
			"name": "中毒塔",
			"hotkey": "4",
			"cost": 25,
			"hp": 200.0,
			"color": Color("#a3e635"),
			"mode": "homing",
			"consumable": false,
			"range": 126.0,
			"dmg": 10.0,
			"cooldown": 0.95,
			"proj_speed": 410.0,
			"splash": 28.0,
			"slow_factor": 1.0,
			"slow_dur": 0.0,
			"poison_dps": 17.0,
			"poison_dur": 4.0,
			"reflect_dmg": 0.0,
			"desc": "剧毒持续扣血（17/秒，4秒，无视护甲），克制坦克与巨坦",
		},
		{
			"id": "pierce",
			"name": "穿透塔",
			"hotkey": "5",
			"cost": 32,
			"hp": 210.0,
			"color": Color("#e879f9"),
			"mode": "pierce",
			"consumable": false,
			"range": 152.0,
			"dmg": 29.0,
			"cooldown": 1.05,
			"proj_speed": 580.0,
			"splash": 0.0,
			"slow_factor": 1.0,
			"slow_dur": 0.0,
			"poison_dps": 0.0,
			"poison_dur": 0.0,
			"reflect_dmg": 0.0,
			"desc": "直线穿透光束（无视护甲），击穿整排来袭敌军",
		},
		{
			"id": "boomerang",
			"name": "回旋镖",
			"hotkey": "6",
			"cost": 35,
			"hp": 210.0,
			"color": Color("#facc15"),
			"mode": "boomerang",
			"consumable": false,
			"range": 136.0,
			"dmg": 23.0,
			"cooldown": 1.08,
			"proj_speed": 400.0,
			"splash": 0.0,
			"slow_factor": 1.0,
			"slow_dur": 0.0,
			"poison_dps": 0.0,
			"poison_dur": 0.0,
			"reflect_dmg": 0.0,
			"desc": "往返双段切割伤害，适合部署在火力通道旁",
		},
		{
			"id": "furnace",
			"name": "火炉",
			"hotkey": "7",
			"cost": 38,
			"hp": 240.0,
			"color": Color("#ef4444"),
			"mode": "furnace",
			"consumable": false,
			"range": 108.0,
			"dmg": 20.0,
			"cooldown": 1.0,
			"proj_speed": 0.0,
			"splash": 0.0,
			"slow_factor": 1.0,
			"slow_dur": 0.0,
			"poison_dps": 0.0,
			"poison_dur": 0.0,
			"reflect_dmg": 0.0,
			"desc": "每 1 秒对范围内全体敌军烫伤（无视护甲），堵口神塔",
		},
		{
			"id": "barricade",
			"name": "路障",
			"hotkey": "8",
			"cost": 5,
			"hp": 250.0,
			"color": Color("#94a3b8"),
			"mode": "wall",
			"consumable": false,
			"range": 0.0,
			"dmg": 0.0,
			"cooldown": 0.0,
			"proj_speed": 0.0,
			"splash": 0.0,
			"slow_factor": 1.0,
			"slow_dur": 0.0,
			"poison_dps": 0.0,
			"poison_dur": 0.0,
			"reflect_dmg": 0.0,
			"desc": "廉价装甲路障，用于阻挡行军、构筑迷宫与保护后排炮塔",
		},
		{
			"id": "cheval",
			"name": "拒马",
			"hotkey": "9",
			"cost": 12,
			"hp": 320.0,
			"color": Color("#cbd5e1"),
			"mode": "cheval",
			"consumable": false,
			"range": 0.0,
			"dmg": 0.0,
			"cooldown": 0.0,
			"proj_speed": 0.0,
			"splash": 0.0,
			"slow_factor": 0.60,
			"slow_dur": 1.6,
			"poison_dps": 0.0,
			"poison_dur": 0.0,
			"reflect_dmg": 14.0,
			"desc": "反装甲刺障：敌人攻击拒马时会受到 14 点反伤并减速 40%，克制拆墙敌军",
		},
	]


static func get_unit_defs() -> Array[Dictionary]:
	return [
		{
			"id": "infantry",
			"name": "小兵",
			"cost": 8,
			"hp": 40.0,
			"speed": 78.0,
			"radius": 9.5,
			"armor": 0.0,
			"atk_dmg": 10.0,
			"atk_cd": 0.75,
			"base_dmg": 1,
			"flow_kind": "agile",
			"color": Color("#4ade80"),
			"desc": "超廉价极速出兵步兵，适合大规模人海战术淹没单体防线，怕范围炮与火炉",
		},
		{
			"id": "recon",
			"name": "突击车",
			"cost": 18,
			"hp": 60.0,
			"speed": 126.0,
			"radius": 10.5,
			"armor": 0.0,
			"atk_dmg": 15.0,
			"atk_cd": 0.78,
			"base_dmg": 1,
			"flow_kind": "agile",
			"color": Color("#eab308"),
			"desc": "高移速绕路奇兵，擅长从薄弱防线缝隙直插大本营",
		},
		{
			"id": "bomber",
			"name": "自爆车",
			"cost": 88,
			"hp": 104.0,
			"speed": 148.0,
			"radius": 11.5,
			"armor": 0.0,
			"atk_dmg": 400.0,
			"atk_cd": 0.35,
			"base_dmg": 2,
			"flow_kind": "siege",
			"color": Color("#ef4444"),
			"desc": "极速破阵车：撞上建筑触发 400 巨额范围自爆，中途被击毁则造成一半(200)殉爆伤害",
		},
		{
			"id": "apc",
			"name": "装甲车",
			"cost": 38,
			"hp": 165.0,
			"speed": 66.0,
			"radius": 13.0,
			"armor": 0.15,
			"atk_dmg": 28.0,
			"atk_cd": 0.85,
			"base_dmg": 2,
			"flow_kind": "agile",
			"color": Color("#64748b"),
			"desc": "15% 轻甲运兵车，被摧毁后原地冲出 3 名小兵继续推进",
		},
		{
			"id": "tank",
			"name": "主战坦克",
			"cost": 55,
			"hp": 310.0,
			"speed": 36.0,
			"radius": 15.0,
			"armor": 0.30,
			"atk_dmg": 38.0,
			"atk_wall_dmg": 105.0,
			"atk_range": 2.0,
			"atk_cd": 1.0,
			"base_dmg": 2,
			"flow_kind": "siege",
			"color": Color("#4d7c0f"),
			"desc": "30% 重甲远程破障车（射程2.0格，不吃拒马反伤）：对路障/拒马105高伤，对炮塔38伤",
		},
		{
			"id": "boss",
			"name": "重装巨坦",
			"cost": 220,
			"hp": 960.0,
			"speed": 20.0,
			"radius": 18.5,
			"armor": 0.25,
			"atk_dmg": 115.0,
			"atk_range": 2.4,
			"atk_cd": 1.0,
			"base_dmg": 5,
			"flow_kind": "siege",
			"color": Color("#dc2626"),
			"desc": "2.4格远程主炮 + 480范围护盾，保护附近小弟协同强推，突破扣基地 5 血",
		},
	]


static func find_building_def_index(bid: String) -> int:
	var defs: Array[Dictionary] = get_building_defs()
	for i in range(defs.size()):
		if str(defs[i]["id"]) == bid:
			return i
	return -1


static func find_unit_def(uid: String) -> Dictionary:
	var defs: Array[Dictionary] = get_unit_defs()
	for d in defs:
		if str(d["id"]) == uid:
			return d
	return {}


static func get_side_build_range(side: String) -> Vector2i:
	if side == "blue":
		return Vector2i(BLUE_MIN_X, BLUE_MAX_X)
	return Vector2i(RED_MIN_X, RED_MAX_X)


static func is_valid_build_cell(side: String, cell: Vector2i) -> bool:
	if cell.y < 0 or cell.y >= GRID_ROWS:
		return false
	var xr: Vector2i = get_side_build_range(side)
	return cell.x >= xr.x and cell.x <= xr.y


static func get_round_income(round_num: int) -> int:
	return 160 + round_num * 30


static func get_attack_tech_mult(round_num: int) -> float:
	if round_num <= 3:
		return 1.0
	return 1.0 + float(round_num - 3) * 0.10


# 开局发送给 AI 的详细规则说明书（同时作为每回合 system 提示词）
static func build_rules_manual(side: String) -> String:
	var side_cn: String = "蓝方（左侧阵营）" if side == "blue" else "红方（右侧阵营）"
	var xr: Vector2i = get_side_build_range(side)
	var opp_side: String = "red" if side == "blue" else "blue"
	var oxr: Vector2i = get_side_build_range(opp_side)
	var enemy_base_col: int = RED_BASE_X if side == "blue" else BLUE_BASE_X
	var own_base_col: int = BLUE_BASE_X if side == "blue" else RED_BASE_X
	var spawn_col: int = BLUE_SPAWN_X if side == "blue" else RED_SPAWN_X
	var push_dir: String = "从左向右推进，突破红方大本营(x=%d)" % enemy_base_col if side == "blue" else "从右向左推进，突破蓝方大本营(x=%d)" % enemy_base_col
	var ex_wall_x: int = xr.y if side == "blue" else xr.x
	var ex_tower_x: int = (xr.y - 2) if side == "blue" else (xr.x + 2)
	var ex_air_x: int = (oxr.x + 2) if side == "blue" else (oxr.y - 2)

	return """你是《双边自由塔防对垒》的对战玩家，当前独立操控【%s】。
请仔细阅读并严格遵守以下完整游戏规则，通过合理的攻防博弈击败对手：

【一、战场布局与坐标体系】
1. 战场为 32 列 × 10 行网格：列 x 范围为 0..31，行 y 范围为 0..9（共 10 条横行通道）。
2. 己方大本营在 x=%d 整列（初始生命 50），敌方大本营在 x=%d 整列（初始生命 50）。
3. 己方合法建造区：x=%d..%d，y=0..9（共 14×10 格）；敌方建造区：x=%d..%d，y=0..9。
4. 中间 x=15..16 为前线集结带（不可建造）；己方派出的部队会在 x=%d 的指定行 y 出生，%s。
5. 胜负条件：任意敌军单位冲入大本营列即扣除对应基地生命；先将对手大本营生命打至 0 的一方获胜！

【二、回合流程与经济机制】
1. 每回合分「准备阶段」和「战斗阶段」：
   - 准备阶段双方同时盲选部署建筑、派遣部队、或预约空袭（看不到对方本回合的新操作）。
   - 战斗阶段双方部队同时出击自动战斗，直到所有部队阵亡或突破大本营。
2. 经济来源：
   - 第 1 回合双方初始资金各 320g；从第 2 回合起，每回合初双方各获得递增军费 `160 + 回合数 × 30`（如第 2 回合 +220g，第 5 回合 +310g）。
   - 击杀敌军可获其造价约 25%% 的金币赏金；拆毁敌方建筑可获其总投入 20%% 的拆塔赏金。
3. 建筑维护与军工科技：
   - 每回合战斗结束后，场上存活建筑保留剩余血量（不会自动回血），消耗与破口可跨回合累积。
   - **进攻军工科技**：从第 4 回合起，双方新派出部队的生命值、巨坦护盾与拆建筑伤害每回合递增 +10%%（第 4 回合 +10%%，第 6 回合 +30%%，第 10 回合 +70%%），确保中后期进攻可打破铁桶僵局。

【三、核心战斗与寻路机制（重要！）】
1. **双方士兵见面不会互打**：蓝军只攻击红方建筑与红方大本营，红军只攻击蓝方建筑与蓝方大本营；己方炮塔只攻击攻入己方半场的敌军。
2. **多路并行出兵 · 车道粘性智能寻路**：
   - 不同行（row）的部队会**同时并行出兵**，且每支部队只会在自己出兵行上下 ±1 行走廊内智能绕路或强拆，不会跨半张图全挤到同一行，非常支持多路分推与声东击西！
   - 若某一路完全封死，部队会集中火力拆穿走廊内总血量最薄的突破口。
3. **护甲与破甲克制**：
   - 装甲车有 15%% 护甲、主战坦克有 30%% 护甲、重装巨坦有 25%% 护甲（减免常规炮弹伤害）。
   - **中毒持续扣血、穿透光束、火炉每秒烫伤、拒马近战反伤**均**无视护甲**，是克制重甲单位的核心手段！

【四、可建造防御设施（op: "build" / "upgrade" / "sell"）】
（射程单位为格，每格宽 1；所有建筑最高可升至 Lv.3：Lv2 费用=基础价×0.6，Lv3 费用=基础价×0.9，每次升级 +45%% 生命并强化输出与射程，满血 Lv.3 核心塔可扛下一次空袭；出售返还累计投入的 70%%）
- rapid（速射塔）：18g | HP 190 | 单伤 18 / 冷却 0.42s / 射程 2.6格 | 高射速单体，性价比极高，擅长点杀小兵、突击车与自爆车
- cannon（范围炮）：28g | HP 220 | 溅射伤 33 / 冷却 1.15s / 射程 2.4格 / 溅射半径 1.15格 | 轰炸密集集群
- frost（减速塔）：22g | HP 200 | 溅射伤 11 / 冷却 0.88s / 射程 2.4格 | 范围 50%% 减速 2.2s，克制高速兵与自爆车
- poison（中毒塔）：25g | HP 200 | 初伤 10 + 17/秒持续毒伤(4秒，无视护甲) / 射程 2.5格 | 持久削血，克制坦克与巨坦
- pierce（穿透塔）：32g | HP 210 | 伤 29(无视护甲) / 冷却 1.05s / 射程 3.0格 | 直线穿透光束不消失，打穿整排敌军
- boomerang（回旋镖）：35g | HP 210 | 单程伤 23(去+回双段) / 冷却 1.08s / 射程 2.7格 | 对直线推进部队造成双倍切割
- furnace（火炉）：38g | HP 240 | 每1秒对 2.2格内全体敌军造成 20 烫伤(无视护甲) | 卡口与路障拐角神塔
- barricade（路障）：5g | HP 250 | 无攻击 | 廉价掩体，用来封路、诱导走位、帮后排炮塔抗伤害和挡自爆车
- cheval（拒马）：12g | HP 320 | 无主动攻击 | 敌人攻击它时反弹 14 点破甲伤害并减速 40%%(1.6s)，克制近战拆墙兵

【五、可派遣进攻兵种（op: "spawn"）】
- infantry（小兵）：8g | HP 40 | 移速 78 | 拆建筑 10/0.75s | 突破扣 1 血 | 超廉价且极速连发，适合大规模人海战术淹没单体防线（怕范围炮/火炉/穿透）
- recon（突击车）：18g | HP 60 | 移速 126 | 拆建筑 15/0.78s | 突破扣 1 血 | 高移速奇袭兵，专门钻防线缺口
- bomber（自爆车）：88g | HP 104 | 移速 148 | 极速破阵车：撞上建筑主动自爆对周围 1.5 格内敌方建筑造成 400 巨额伤害（可炸穿 Lv.2 升级塔），若中途被炮塔打爆则只造成一半（200）殉爆伤害 | 突破扣 2 血
- apc（装甲车）：38g | HP 165 | 移速 66 | 15%% 护甲 | 拆建筑 28/0.85s | 被毁原地冲出 3 名小兵 | 突破扣 2 血
- tank（主战坦克）：55g | HP 310 | 移速 36 | 30%% 护甲 | 射程 2.0格远程炮击（不吃拒马反伤）| 拆路障/拒马 105/1.0s，拆炮塔 38/1.0s | 突破扣 2 血 | 远程破障先锋
- boss（重装巨坦）：220g | HP 960 + 480 范围护盾 | 移速 20 | 25%% 护甲 | 射程 2.4格远程主炮（不吃拒马反伤）| 拆建筑 115/1.0s | 突破扣 5 血 | 护盾优先吸收自身与附近随行小弟的伤害

【六、免费战术技能：3×3 呼叫空袭（op: "airstrike"）】
- 不消耗金币！第 1 回合锁定不可用，从第 2 回合起解锁；每回合限用 1 次，使用后进入 2 回合冷却（当 round >= 2 且 state.my_airstrike_cd == 0 时可用）。
- 指令：{"op": "airstrike", "x": 敌方建造区内x, "y": 0..9}，战斗打响时战机飞掠并对以目标点为中心的 3×3（9 格）范围内所有敌方建筑造成「260 + 目标最大生命 35%%」的破防伤害（可摧毁满血 Lv.1/Lv.2 塔与路障/拒马，重创 Lv.3 核心塔至残血）。
- 强烈建议在对手建筑密集时配合主力部队在同一路使用，瞬间撕开突破口！

【七、输出格式要求（必须严格只返回单个纯 JSON 对象，禁止附带解释文字）】
{
  "thought": "不超过40字的简短中文想法（会展示在屏幕上方）",
  "actions": [
    {"op": "build", "type": "barricade", "x": %d, "y": 4},
    {"op": "build", "type": "pierce", "x": %d, "y": 4},
    {"op": "upgrade", "x": %d, "y": 4},
    {"op": "sell", "x": %d, "y": 1},
    {"op": "airstrike", "x": %d, "y": 5},
    {"op": "spawn", "unit": "tank", "row": 5, "count": 2},
    {"op": "spawn", "unit": "recon", "row": 8, "count": 3}
  ]
}
注意：actions 累计花费不得超过 state.my_gold，建造坐标必须在己方建造区且为空格，空袭坐标必须在敌方建造区且 my_airstrike_cd == 0，无效指令会被裁判自动跳过。""" % [
		side_cn,
		own_base_col,
		enemy_base_col,
		xr.x,
		xr.y,
		oxr.x,
		oxr.y,
		spawn_col,
		push_dir,
		ex_wall_x,
		ex_tower_x,
		ex_tower_x,
		ex_wall_x,
		ex_air_x,
	]


# 内置离线脚本 AI（保守铁桶防线 + 蓄力防守反击风格，零联网依赖，也可作为外部 API 超时兜底）
static func decide_local_ai(side: String, state: Dictionary, style_seed: int = 0) -> Dictionary:
	var budget: int = int(state.get("my_gold", 0))
	var round_num: int = int(state.get("round", 1))
	var my_base_hp: int = int(state.get("my_base_hp", BASE_HP))
	var enemy_base_hp: int = int(state.get("enemy_base_hp", BASE_HP))
	var my_air_cd: int = int(state.get("my_airstrike_cd", 0))
	var my_buildings: Array = state.get("my_buildings", [])
	var enemy_buildings: Array = state.get("enemy_buildings", [])
	var xr: Vector2i = get_side_build_range(side)
	var front_x: int = xr.y if side == "blue" else xr.x
	var step_back: int = -1 if side == "blue" else 1

	# 预建建筑费用查询表
	var cost_map: Dictionary = {}
	for d in get_building_defs():
		cost_map[str(d["id"])] = int(d["cost"])

	var occupied: Dictionary = {}
	var row_my_power: Array[float] = []
	var row_enemy_power: Array[float] = []
	for y in range(GRID_ROWS):
		row_my_power.append(0.0)
		row_enemy_power.append(0.0)

	var my_walls: int = 0
	var my_towers: int = 0
	var my_lv2_towers: int = 0
	var type_counts: Dictionary = {
		"rapid": 0, "cannon": 0, "frost": 0, "poison": 0,
		"pierce": 0, "boomerang": 0, "furnace": 0, "barricade": 0, "cheval": 0,
	}

	for b in my_buildings:
		var bx: int = int(b["x"])
		var by: int = int(b["y"])
		var btype: String = str(b["type"])
		var lv: int = int(b["level"])
		occupied[Vector2i(bx, by)] = true
		type_counts[btype] = int(type_counts.get(btype, 0)) + 1
		if btype in ["barricade", "cheval"]:
			my_walls += 1
		else:
			my_towers += 1
			if lv >= 2:
				my_lv2_towers += 1
		var wt: float = (2.2 if btype == "cheval" else 1.5) if btype in ["barricade", "cheval"] else (4.2 * float(lv))
		for dy in range(-1, 2):
			var ny: int = by + dy
			if ny >= 0 and ny < GRID_ROWS:
				row_my_power[ny] += wt * (1.0 if dy == 0 else 0.45)

	for eb in enemy_buildings:
		var eby: int = int(eb["y"])
		var wt: float = 1.4 if str(eb["type"]) in ["barricade", "cheval"] else (4.0 * float(eb["level"]))
		for dy in range(-1, 2):
			var ny: int = eby + dy
			if ny >= 0 and ny < GRID_ROWS:
				row_enemy_power[ny] += wt * (1.0 if dy == 0 else 0.5)

	var min_row_power: float = 999.0
	for y in range(GRID_ROWS):
		min_row_power = minf(min_row_power, row_my_power[y])

	# 保守铁桶防线评估：先筑成纵深防线并升级抗空袭核心塔，再把富余军费投入致命防守反击
	var fortress_core_ready: bool = (my_walls >= 8 and my_towers >= 10 and min_row_power >= 6.0)
	var fortress_hardened: bool = (fortress_core_ready and my_lv2_towers >= 5)
	var def_ratio: float = 0.90
	if fortress_hardened:
		def_ratio = 0.42
	elif fortress_core_ready:
		def_ratio = 0.72
	if my_base_hp <= 30 or my_base_hp < enemy_base_hp - 5:
		def_ratio = minf(0.95, def_ratio + 0.12)

	var def_budget: int = roundi(float(budget) * def_ratio)
	var spent: int = 0
	var actions: Array[Dictionary] = []
	var thought_parts: Array[String] = []

	# 纵深防御列：前排拒马盾墙 -> 近距火炉/减速杀伤区 -> 中距破甲炮塔（避开自爆溅射） -> 二线防空袭盾墙 -> 纵深后备火力网
	var wall1_x: int = front_x + step_back * 1
	var tower1_x: int = front_x + step_back * 2
	var tower2_x: int = front_x + step_back * 3
	var wall2_x: int = front_x + step_back * 5
	var tower3_x: int = front_x + step_back * 6

	# 1. 优先将前中排健康 1 级核心炮塔升至 Lv.2（满血可硬扛 250 伤空袭），再逐步冲 Lv.3（扛自爆车）
	var upgraded_cnt: int = 0
	if round_num >= 2 and my_towers >= 4:
		var up_candidates: Array[Dictionary] = []
		for b in my_buildings:
			var btype: String = str(b["type"])
			var lv: int = int(b["level"])
			if btype == "barricade" or lv >= MAX_BUILDING_LEVEL:
				continue
			var bhp: float = float(b.get("hp", 100.0))
			var bmhp: float = maxf(1.0, float(b.get("max_hp", 100.0)))
			if bhp < bmhp * 0.55:
				continue
			var prio: float = (100.0 if lv == 1 else 45.0)
			if btype == "cheval":
				prio -= 35.0
			elif btype in ["furnace", "frost", "poison", "pierce"]:
				prio += 18.0
			prio += (bhp / bmhp) * 10.0
			up_candidates.append({"b": b, "prio": prio})
		up_candidates.sort_custom(func(a: Dictionary, b_item: Dictionary) -> bool: return float(a["prio"]) > float(b_item["prio"]))

		for cand in up_candidates:
			if upgraded_cnt >= 4 or spent >= def_budget - 10:
				break
			var b: Dictionary = cand["b"]
			var btype: String = str(b["type"])
			var lv: int = int(b["level"])
			var base_c: int = int(cost_map.get(btype, 25))
			var up_c: int = roundi(float(base_c) * (0.6 if lv == 1 else 0.9))
			if spent + up_c <= def_budget:
				actions.append({"op": "upgrade", "x": int(b["x"]), "y": int(b["y"])})
				spent += up_c
				upgraded_cnt += 1
				if lv == 1 and btype != "cheval":
					my_lv2_towers += 1
		if upgraded_cnt > 0:
			thought_parts.append("强化%d座抗空袭塔" % upgraded_cnt)

	# 2. 找出最薄弱通道，层层筑城（优先封口、再叠纵深交叉火力）
	var weak_rows: Array[int] = []
	for y in range(GRID_ROWS):
		weak_rows.append(y)
	weak_rows.sort_custom(func(a: int, b: int) -> bool: return row_my_power[a] < row_my_power[b])

	var built_walls: int = 0
	var built_towers: int = 0

	# 2A. 第一道前沿盾墙：迅速封锁薄弱行（第 2 回合起优先 320 血抗空袭拒马）
	for target_y in weak_rows:
		if spent >= def_budget - 5:
			break
		var w1_cell := Vector2i(wall1_x, target_y)
		if is_valid_build_cell(side, w1_cell) and not occupied.has(w1_cell):
			var prefer_cheval: bool = (round_num >= 2 and (def_budget - spent) >= 12) or ((target_y + style_seed) % 2 == 0 and (def_budget - spent) >= 60)
			var w_type: String = "cheval" if (prefer_cheval and spent + 12 <= def_budget) else "barricade"
			var w_cost: int = int(cost_map[w_type])
			if spent + w_cost <= def_budget:
				actions.append({"op": "build", "type": w_type, "x": wall1_x, "y": target_y})
				occupied[w1_cell] = true
				spent += w_cost
				built_walls += 1
				my_walls += 1
				row_my_power[target_y] += 2.2 if w_type == "cheval" else 1.5

	# 2B. 第一火力线（贴近前墙，覆盖拆墙敌军：减速 + 火炉 + 速射 + 中毒）
	weak_rows.sort_custom(func(a: int, b: int) -> bool: return row_my_power[a] < row_my_power[b])
	for target_y in weak_rows:
		if built_towers >= 6 or spent >= def_budget - 18:
			break
		var t1_cell := Vector2i(tower1_x, target_y)
		if is_valid_build_cell(side, t1_cell) and not occupied.has(t1_cell):
			var pick1: String = "rapid"
			if int(type_counts["frost"]) < 3 and (target_y % 3 == (style_seed % 3)):
				pick1 = "frost"
			elif round_num >= 2 and int(type_counts["furnace"]) < 3 and (def_budget - spent) >= 38:
				pick1 = "furnace"
			elif int(type_counts["frost"]) < int(type_counts["rapid"]):
				pick1 = "frost"
			elif round_num >= 2 and int(type_counts["poison"]) <= int(type_counts["frost"]):
				pick1 = "poison"
			var c1: int = int(cost_map[pick1])
			if spent + c1 > def_budget:
				pick1 = "rapid"
				c1 = int(cost_map["rapid"])
			if spent + c1 <= def_budget:
				actions.append({"op": "build", "type": pick1, "x": tower1_x, "y": target_y})
				occupied[t1_cell] = true
				spent += c1
				built_towers += 1
				my_towers += 1
				type_counts[pick1] = int(type_counts[pick1]) + 1
				row_my_power[target_y] += 4.2

	# 2C. 第二火力线（避开前墙自爆车 1.48 格溅射：穿透 + 中毒 + 范围炮 + 回旋镖）
	weak_rows.sort_custom(func(a: int, b: int) -> bool: return row_my_power[a] < row_my_power[b])
	for target_y in weak_rows:
		if built_towers >= 8 or spent >= def_budget - 18:
			break
		var t2_cell := Vector2i(tower2_x, target_y)
		if is_valid_build_cell(side, t2_cell) and not occupied.has(t2_cell):
			var pick2: String = "poison"
			if round_num == 1:
				pick2 = "rapid" if (target_y % 2 == 0) else "frost"
			elif int(type_counts["pierce"]) <= int(type_counts["poison"]):
				pick2 = "pierce"
			elif int(type_counts["cannon"]) < 3:
				pick2 = "cannon"
			elif int(type_counts["boomerang"]) < 2:
				pick2 = "boomerang"
			var c2: int = int(cost_map[pick2])
			if spent + c2 > def_budget:
				pick2 = "rapid"
				c2 = int(cost_map["rapid"])
			if spent + c2 <= def_budget:
				actions.append({"op": "build", "type": pick2, "x": tower2_x, "y": target_y})
				occupied[t2_cell] = true
				spent += c2
				built_towers += 1
				my_towers += 1
				type_counts[pick2] = int(type_counts[pick2]) + 1
				row_my_power[target_y] += 4.2

	# 2D. 纵深二道防线（在前沿 3x3 空袭区之外构筑二线拒马墙与后备堡垒，防一轮打穿）
	if round_num >= 2 and spent < def_budget - 12:
		weak_rows.sort_custom(func(a: int, b: int) -> bool: return row_my_power[a] < row_my_power[b])
		for target_y in weak_rows:
			if spent >= def_budget - 12:
				break
			var w2_cell := Vector2i(wall2_x, target_y)
			if is_valid_build_cell(side, w2_cell) and not occupied.has(w2_cell):
				var w2_type: String = "cheval" if (spent + 12 <= def_budget) else "barricade"
				var w2_c: int = int(cost_map[w2_type])
				if spent + w2_c <= def_budget:
					actions.append({"op": "build", "type": w2_type, "x": wall2_x, "y": target_y})
					occupied[w2_cell] = true
					spent += w2_c
					built_walls += 1
					my_walls += 1
					row_my_power[target_y] += 2.0
			var t3_cell := Vector2i(tower3_x, target_y)
			if is_valid_build_cell(side, t3_cell) and not occupied.has(t3_cell) and spent + 25 <= def_budget:
				var pick3: String = "pierce" if (spent + 32 <= def_budget and (target_y % 2 == 0)) else "poison"
				var c3: int = int(cost_map[pick3])
				if spent + c3 <= def_budget:
					actions.append({"op": "build", "type": pick3, "x": tower3_x, "y": target_y})
					occupied[t3_cell] = true
					spent += c3
					built_towers += 1
					my_towers += 1
					type_counts[pick3] = int(type_counts[pick3]) + 1
					row_my_power[target_y] += 4.2

	if built_walls > 0 or built_towers > 0:
		thought_parts.append("加固铁桶纵深防线")

	# 3. 蓄力防守反击决策：平时绝不零散送兵资敌，防线稳固且攒够重拳或抓住对手空门时一波打穿！
	var atk_budget: int = budget - spent
	var attack_rows: Array[int] = []
	for y in range(GRID_ROWS):
		attack_rows.append(y)
	attack_rows.sort_custom(func(a: int, b: int) -> bool: return row_enemy_power[a] < row_enemy_power[b])
	var weakest_enemy_row: int = attack_rows[0]
	var min_enemy_power: float = row_enemy_power[weakest_enemy_row]
	var main_row: int = attack_rows[style_seed % mini(2, attack_rows.size())] if row_enemy_power[attack_rows[0]] == row_enemy_power[attack_rows[mini(1, attack_rows.size() - 1)]] else weakest_enemy_row
	var flank_row: int = attack_rows[mini(1, attack_rows.size() - 1)]

	var can_airstrike: bool = (round_num >= 2 and my_air_cd <= 0 and enemy_buildings.size() >= 3)
	var fortress_now_solid: bool = (my_walls >= 8 and my_towers >= 10)
	var trigger_counter_attack: bool = (
		(fortress_now_solid and atk_budget >= 200)
		or (round_num >= 4 and can_airstrike and atk_budget >= 160)
		or (atk_budget >= 280)
		or (enemy_base_hp <= 14 and atk_budget >= 110)
	)

	if trigger_counter_attack:
		# 3A. 若空袭就绪，优先锁定能直接炸毁最多 1 级塔/残血建筑的 3x3 集群，炸开缺口再全军压上
		if can_airstrike:
			var opp_side: String = "red" if side == "blue" else "blue"
			var exr: Vector2i = get_side_build_range(opp_side)
			var best_score: float = 0.0
			var best_cx: int = exr.x + 1
			var best_cy: int = main_row
			for x0 in range(exr.x, exr.y - 1):
				for y0 in range(0, GRID_ROWS - 2):
					var sc: float = 0.0
					for eb in enemy_buildings:
						var ex: int = int(eb["x"])
						var ey: int = int(eb["y"])
						if ex >= x0 and ex <= x0 + 2 and ey >= y0 and ey <= y0 + 2:
							var is_wall: bool = str(eb["type"]) in ["barricade", "cheval"]
							var e_hp: float = float(eb.get("hp", 200.0))
							var e_mhp: float = float(eb.get("max_hp", 200.0))
							var strike_est: float = 260.0 + e_mhp * 0.35
							var kill_bonus: float = 1.6 if e_hp <= strike_est else 0.95
							sc += (1.1 if is_wall else (3.2 * float(eb["level"]))) * kill_bonus
					if sc > best_score:
						best_score = sc
						best_cx = x0 + 1
						best_cy = y0 + 1
			if best_score >= 4.0:
				actions.append({"op": "airstrike", "x": best_cx, "y": best_cy})
				main_row = clampi(best_cy, 0, GRID_ROWS - 1)
				thought_parts.append("空袭撕开第%d路缺口" % main_row)

		# 3B. 高浓缩装甲重拳反击（巨坦护盾 + 自爆开路 + 坦克碾压 + 突击车冲基地）
		var spawned_heavy: bool = false
		if round_num >= 3 and atk_budget >= 260:
			actions.append({"op": "spawn", "unit": "boss", "row": main_row, "count": 1})
			atk_budget -= 220
			spawned_heavy = true
			thought_parts.append("巨坦带队第%d路防守反击" % main_row)
		if enemy_buildings.size() >= 3 and atk_budget >= 88:
			var b_cnt: int = mini(2, atk_budget / 88)
			actions.append({"op": "spawn", "unit": "bomber", "row": main_row, "count": b_cnt})
			atk_budget -= b_cnt * 88
			spawned_heavy = true
		if atk_budget >= 55:
			var t_cnt: int = mini(4, atk_budget / 55)
			actions.append({"op": "spawn", "unit": "tank", "row": main_row, "count": t_cnt})
			atk_budget -= t_cnt * 55
			if not spawned_heavy:
				thought_parts.append("重装坦克第%d路反击破阵" % main_row)
			spawned_heavy = true
		if atk_budget >= 38:
			var a_cnt: int = mini(3, atk_budget / 38)
			actions.append({"op": "spawn", "unit": "apc", "row": main_row, "count": a_cnt})
			atk_budget -= a_cnt * 38
		if atk_budget >= 18:
			var r_cnt: int = mini(5, atk_budget / 18)
			actions.append({"op": "spawn", "unit": "recon", "row": flank_row if min_enemy_power < 4.0 else main_row, "count": r_cnt})
			atk_budget -= r_cnt * 18
		if atk_budget >= 8 and spawned_heavy:
			var i_cnt: int = mini(12, atk_budget / 8)
			actions.append({"op": "spawn", "unit": "infantry", "row": main_row, "count": i_cnt})
			atk_budget -= i_cnt * 8
	elif round_num >= 2 and min_enemy_power < 1.0 and atk_budget >= 36:
		# 对手出现完全空防的漏洞通道，低成本突击车偷家惩罚，其余军费继续留存蓄力
		var punish_cnt: int = mini(3, atk_budget / 18)
		actions.append({"op": "spawn", "unit": "recon", "row": weakest_enemy_row, "count": punish_cnt})
		thought_parts.append("抓住第%d路空门派突击车反击" % weakest_enemy_row)
	else:
		# 极致隐忍蓄力：不派零散炮灰送对手赏金，存钱准备防线升级与下波总攻
		thought_parts.append("隐忍蓄力存钱待机反击")

	var thought: String = "，".join(thought_parts) if not thought_parts.is_empty() else "严防死守，蓄力待机反击"
	return {
		"thought": thought.left(44),
		"actions": actions,
	}
