"use strict";
const $ = id => document.getElementById(id);
const fileInput = $("file"), fightsInput = $("fight"), actors = $("actor"), references = $("reference");
const confirmation = $("comparable"), analyzeButton = $("analyze"), statusLine = $("status"), report = $("report");
let file, fights = [], busy = false;
const number = value => Math.round(value).toLocaleString("zh-CN");
const percent = (a, b) => b > 0 ? (a * 100 / b).toFixed(1) + "%" : "—";
const sec = value => value.toFixed(1) + " 秒";
const activeFight = () => fights[Number(fightsInput.value)];
const fightLabel = f => f.name + " · " + f.stamp + " · " + (f.killed ? "击杀" : "未击杀") + " · " + sec(f.end - f.from);

function element(tag, value, parent) {
  const node = document.createElement(tag);
  if (value !== null) node.textContent = value;
  parent?.append(node);
  return node;
}

function option(select, value, name) {
  element("option", name, select).value = value;
}

function updateControls() {
  fileInput.disabled = busy;
  fightsInput.disabled = busy || fights.length === 0;
  actors.disabled = busy || !actors.options.length;
  references.disabled = busy || references.options.length < 2;
  confirmation.disabled = busy;
  $("compareCheck").hidden = !references.value;
  analyzeButton.disabled = busy || !actors.value || (references.value !== "" && !confirmation.checked);
}

function chooseReferences() {
  references.replaceChildren();
  option(references, "", "仅查看本场");
  confirmation.checked = false;
  const current = activeFight();
  if (!current || !actors.value) return updateControls();
  fights.forEach((f, i) => {
    if (f === current || f.id !== current.id || f.difficulty !== current.difficulty ||
        f.format !== current.format || f.killed !== current.killed || !f.players.has(actors.value)) return;
    const ratio = (f.end - f.from) / (current.end - current.from);
    if (ratio >= 0.8 && ratio <= 1.25) option(references, i, fightLabel(f));
  });
  updateControls();
}

function chooseActors() {
  actors.replaceChildren();
  const current = activeFight();
  if (current) {
    option(actors, "", "选择角色");
    for (const [id, name] of [...current.players].sort((a,b) => a[1].localeCompare(b[1], "zh-CN"))) {
      option(actors, id, name);
    }
    if (actors.options.length === 2) actors.selectedIndex = 1;
  }
  chooseReferences();
}

function table(parent, headers, rows) {
  const wrap = element("div", null, parent);
  wrap.className = "scroll";
  const tbl = element("table", null, wrap);
  const top = element("tr", null, element("thead", null, tbl));
  headers.forEach(h => element("th", h, top).scope = "col");
  const body = element("tbody", null, tbl);
  for (const row of rows) {
    const tr = element("tr", null, body);
    row.forEach(value => element("td", value, tr));
  }
}

function show(result, baseline, title) {
  report.replaceChildren();
  element("h2", title, report);
  const cards = element("div", null, report);
  cards.className = "cards";
  for (const [name, value] of [
    ["战斗时间", sec(result.duration)], ["日志统计伤害", number(result.damage)],
    ["每秒伤害", number(result.damage / result.duration)], ["成功施法事件", number(result.casts.length)],
  ]) {
    const card = element("section", null, cards);
    element("h3", name, card);
    element("div", value, card).className = "metric";
  }
  if (result.unsupported) element("p", "有 " + result.unsupported + " 条伤害事件因字段格式未被识别。", report);
  if (result.targets.length) {
    const panel = element("section", null, report);
    element("h3", "伤害去向", panel);
    const totals = new Map();
    for (const victim of result.targets) {
      const key = victim.role + "|" + victim.display;
      const row = totals.get(key) || {role:victim.role, display:victim.display, units:0, damage:0};
      row.damage += victim.damage;
      row.units++;
      totals.set(key, row);
    }
    table(panel, ["分类","目标与编号","个体数","统计伤害","占比"],
      [...totals.values()].sort((a,b) => b.damage-a.damage).map(row =>
        [row.role, row.display, row.units, number(row.damage), percent(row.damage, result.damage)]));
    element("p", "按日志中的单位标识去重，个体数包含分批出现的目标。未归类和机制伤害仍计入总量。", panel).className = "muted";
  }
  if (result.bursts.length) {
    const panel = element("section", null, report);
    element("h3", "爆发与后续命中", panel);
    const target = unit => unit ? unit.role + " · " + unit.display : "—";
    table(panel, ["时间","爆发技能","日志中的敌方目标","随后首次直接命中"],
      result.bursts.map(e => [sec(e.t), e.name, target(e.direct), target(e.next)]));
    element("p", "只列已识别的爆发技能。后续命中取四秒内本人第一次直接伤害，可能来自在途法术或群攻，不能据此认定玩家选中了该单位。", panel).className = "muted";
  }
  for (const death of result.deaths) {
    const panel = element("section", null, report);
    element("h3", sec(death.t) + " · 死亡前的伤害", panel);
    if (!death.hits.length) element("p","没有可识别的受伤记录。",panel);
    else table(panel, ["距死亡","来源","攻击","日志伤害"],death.hits.map(hit =>
      [sec(death.t-hit.t),hit.source,hit.name,number(hit.amount)]));
    element("p", "最多列出最近三次可识别的受伤事件，数值含过量伤害。环境伤害和缺失事件可能影响判断。", panel).className = "muted";
  }
  if (result.rogue) {
    const { rogue } = result;
    const panel = element("section", null, report);
    element("h3", "敏锐贼 · 切割与影舞", panel);
    if (!rogue.eligible) element("p", "没有足够的切割增益或普攻事件来验证覆盖。", panel);
    else {
      element("p", "切割覆盖了 " + (rogue.eligible - rogue.uncovered.length) + " / " + rogue.eligible +
        " 次命中的普攻（" + percent(rogue.eligible - rogue.uncovered.length, rogue.eligible) + "）。这里按普攻击中时点计算。", panel);
      if (rogue.sliceKnownFrom) element("p", "切割覆盖从 " + sec(rogue.sliceKnownFrom) + " 起可核对。", panel);
      if (rogue.uncovered.length) {
        const times = rogue.uncovered.slice(0, 12).map(sec).join("、");
        element("p", "无切割的普攻出现在 " + times + "。优先回看这些时间点前的终结技和首次切割时机。", panel);
      }
    }
    element("p", "暗影之舞施放 " + rogue.danceCasts + " 次，日志可确认 " + rogue.dance.length + " 个增益窗口。", panel);
    if (rogue.dance.length) table(panel, ["开始", "窗口内伏击", "观测到的敏锐大师重叠"],
      rogue.dance.map(d => [sec(d.from), d.ambushes, sec(d.masterSeconds)]));
  }

  if (result.wreathSteps.length) {
    const note = element("section", null, report);
    element("h3", "埃兰之影 · 烈焰花环", note);
    element("p", "自身花环效果期间记录到暗影步，时间为 " + result.wreathSteps.map(e => sec(e.t)).join("、") +
      "。可以从这些时间点回看移动与伤害。", note);
  }
  if (result.combat) {
    const panel = element("section", null, report);
    element("h3", "战斗贼 · 爆发时间与乱舞目标", panel);
    table(panel, ["技能", "施放时间", "观测到增益窗口", "乱舞复制命中"], result.combat.map(entry => [
      entry.name, entry.casts.map(sec).join("、") || "—", entry.windows.map(w => sec(w.from) + "至" + sec(w.until)).join("、") || "—",
      entry.name === "剑刃乱舞" ? entry.windows.map(w => w.copies + " 次 · " + (w.targets.join("、") || "无可确认目标")).join(" / ") || "—" : "—",
    ]));
    element("p", "结合副目标出现时间，回看乱舞是否覆盖了需要优先处理的目标，以及等待是否影响下一轮爆发。", panel).className = "muted";
  }
  if (result.assassination) {
    const a = result.assassination;
    const panel = element("section", null, report);
    element("h3", "刺杀贼 · 毒伤节奏", panel);
    element("p", "成功施放 " + a.casts + " 次。观测到的毒伤增益覆盖 " +
      (a.events ? percent(a.seconds, result.duration) + "（整场 " + sec(result.duration) + "）" : "无增益事件") + "。", panel);
    if (a.refreshes.length) element("p", "已有毒伤增益时再次刷新 " + a.refreshes.length + " 次。回看 " +
      a.refreshes.slice(0, 12).map(sec).join("、") + "，结合能量和爆发窗口判断是否值得提前刷新。", panel);
  }
  if (result.shadow.some(d => d.id !== 48125)) {
    const panel = element("section", null, report);
    element("h3", "暗牧 · 逐目标持续伤害", panel);
    element("p", "每个目标每秒取一次友方玩家直伤命中，看当时是否有已确认的持续伤害效果。无命中的秒不参与采样。缺少移除事件时可能低估覆盖率。", panel).className = "muted";
    const seen = new Map();
    const targetLabels = new Map();
    for (const row of result.shadow) {
      if (!targetLabels.has(row.guid)) {
        const n = (seen.get(row.target) || 0) + 1;
        seen.set(row.target, n);
        targetLabels.set(row.guid, row.target + (n > 1 ? " #" + n : ""));
      }
    }
    table(panel, ["目标", "技能", "首次记录上 DOT", "确认持续秒数", "可打时点覆盖", "周期命中", "周期伤害"],
      result.shadow.map(row => [targetLabels.get(row.guid), row.name,
        row.first === undefined ? "—" : sec(row.first), row.confirmedSeconds ? sec(row.confirmedSeconds) : "—",
        row.samples ? percent(row.covered, row.samples) + "（" + row.covered + "/" + row.samples + "）" : "—", row.hits, number(row.damage)]));
  }

  const skills = element("section", null, report);
  element("h3", "伤害与暴击", skills);
  element("p", "伤害口径扣除溢出并计入吸收。未命中独列；暴击率按成功伤害事件计算。宠物只统计日志能确认归属的事件。", skills).className = "muted";
  if (baseline) element("p", "暴击反馈对照 " + baseline.title + "。每场每项至少 30 次命中，区间明显分离时才提示偏高或偏低。", skills).className = "muted";
  if (!result.skills.length) element("p", "本场没有该角色可统计的伤害事件。", skills);
  else {
    const ref = new Map(baseline?.result.skills.map(s => [s.key, s]) || []);
    const rows = result.skills.map(row => {
      const label = [row.name, row.periodic && "持续", row.pet && "宠物", row.dance && "影舞内"].filter(Boolean).join(" · ");
      const values = [label, number(row.damage), row.hits, row.crits, row.misses, percent(row.crits, row.hits)];
      if (baseline) {
        const match = ref.get(row.key);
        values.push(match ? match.crits + "/" + match.hits + " · " + percent(match.crits, match.hits) : "—",
          baseline.result.unsupported ? "参考字段不完整" : LiuyueReview.compareCrit(row, match));
      }
      return values;
    });
    const headers = ["技能", "伤害", "命中", "暴击", "未命中", "暴击率"];
    if (baseline) headers.push("参考场次", "对比反馈");
    table(skills, headers, rows);
  }
  const timeline = element("section", null, report);
  element("h3", "个人时间轴", timeline);
  const views = [
    ["成功施法", result.casts.map(e => [sec(e.t), e.name, e.target === "nil" ? "—" : e.target]), ["时间", "技能", "目标"]],
    ["自身可确认的增益事件", result.auras.map(e => [sec(e.t), e.name, { SPELL_AURA_APPLIED: "获得", SPELL_AURA_REFRESH: "刷新", SPELL_AURA_REMOVED: "移除" }[e.type]]), ["时间", "增益", "动作"]],
  ];
  for (const [name, rows, headings] of views) {
    const details = element("details", null, timeline);
    element("summary", name + "（" + rows.length + "）", details);
    details.addEventListener("toggle", () => {
      if (details.open && details.childElementCount === 1 && rows.length) table(details, headings, rows);
    });
  }
}

fileInput.addEventListener("change", async () => {
  file = fileInput.files[0];
  fights = [];
  fightsInput.replaceChildren();
  report.replaceChildren();
  chooseActors();
  if (!file) { statusLine.textContent = ""; return; }
  busy = true;
  updateControls();
  try {
    fights = await LiuyueReview.indexLog(file, p => { statusLine.textContent = "查找首领战 " + percent(p, 1); });
    fights.forEach((f, i) => option(fightsInput, i, fightLabel(f)));
    statusLine.textContent = fights.length ? "找到 " + fights.length + " 场完整首领战。" :
      "没有找到完整首领战。请检查是否为时光服高级战斗日志，并包含首领战开始和结束事件。";
  } catch (error) {
    statusLine.textContent = "读取失败。请重新选择日志文件。";
    console.error(error);
  } finally {
    busy = false;
    chooseActors();
  }
});
fightsInput.addEventListener("change", chooseActors);
actors.addEventListener("change", chooseReferences);
references.addEventListener("change", () => { confirmation.checked = false; updateControls(); });
confirmation.addEventListener("change", updateControls);
analyzeButton.addEventListener("click", async () => {
  busy = true;
  updateControls();
  report.replaceChildren();
  const fight = activeFight(), actor = actors.value;
  const title = fight.players.get(actor) + " · " + fightLabel(fight);
  try {
    const result = await LiuyueReview.analyze(file, fight, actor, p => { statusLine.textContent = "读取本场事件 " + percent(p, 1); });
    let reference = null;
    if (!result.complete) throw new Error("Encounter changed after indexing");
    if (references.value && confirmation.checked && !result.unsupported) {
      const f = fights[Number(references.value)];
      const data = await LiuyueReview.analyze(file, f, actor, p => { statusLine.textContent = "读取参考场次 " + percent(p, 1); });
      if (data.complete) reference = { result: data, title: fightLabel(f) };
    }
    show(result, reference, title);
    statusLine.textContent = "复盘已生成。";
  } catch (error) {
    statusLine.textContent = "分析失败。请重新选择日志后再试。";
    console.error(error);
  } finally {
    busy = false;
    updateControls();
  }
});
