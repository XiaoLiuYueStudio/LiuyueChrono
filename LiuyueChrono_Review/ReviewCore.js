(function () {
  "use strict";
  const damageTypes = new Set(["SWING_DAMAGE", "SPELL_DAMAGE", "SPELL_PERIODIC_DAMAGE", "RANGE_DAMAGE", "DAMAGE_SHIELD", "DAMAGE_SPLIT"]);
  const missTypes = new Set(["SWING_MISSED", "SPELL_MISSED", "SPELL_PERIODIC_MISSED", "RANGE_MISSED", "DAMAGE_SHIELD_MISSED"]);
  const auraTypes = new Set(["SPELL_AURA_APPLIED", "SPELL_AURA_REFRESH", "SPELL_AURA_REMOVED"]);
  const sliceIds = new Set([5171, 6774]);
  const danceId = 51713;
  const masterId = 31665;
  const wreathIds = new Set([29946, 29947]);
  const shadowstepId = 36554;
  const combatCooldowns = new Map([[13877, "剑刃乱舞"], [51690, "杀戮盛筵"], [13750, "冲动"]]);
  const bladeFlurryDamage = 22482;
  const envenomIds = new Set([32645, 32684, 57992, 57993]);
  const shadowDots = new Map([[48160, "吸血鬼之触"], [48125, "暗言术：痛"], [48300, "噬灵疫病"]]);
  const ambushIds = new Set([8676, 8724, 8725, 11267, 11268, 11269, 27441, 48689, 48690, 48691]);
  const isEnemy = flags => (Number(flags) & 0x40) !== 0;
  const isCompanion = guid => /^(Pet|Creature|Vehicle)-/.test(guid || "");
  const positive = value => Math.max(0, Number(value) || 0);

  // 与主插件 TargetPolicy 的身份分类对照。离线文件只读，不依赖游戏加载插件。
  const encounters = {
    649: {"main":[18831],"partner":[18832,18834,18835,18836],"add":[18847]},
    650: {"main":[19044]},
    651: {"main":[17257],"channel":[17256],"add":[17454]},
    652: {"phase":[16151,15550],"main":[16152],"other":[14881]},
    653: {"main":[15687],"guest":[17007,19872,19873,19874,19875,19876]},
    654: {"main":[16457],"other":[184259,184261]},
    655: {"actor":[17521,17533,17534,17535,17543,17546,17547,18168],"pending":[17548],"other":[16468]},
    656: {"main":[15691],"add":[17096,19781,19782,19783],"other":[16492]},
    657: {"main":[15688],"add":[17229,17267],"rescue":[17248],"object":[17265]},
    658: {"main":[16524],"pending":[17167]},
    659: {"main":[15689],"object":[16697,17367,17368,17369]},
    660: {"pending":[21684,21752]},
    661: {"main":[15690],"object":[17646],"pending":[17650]},
    662: {"main":[17225],"add":[17261]},
    744: {"main":[33113]},
    745: {"main":[33118],"add":[33121]},
    746: {"main":[33186],"add":[33388,33453,33846]},
    747: {"main":[33293],"part":[33329],"add":[33343,33344,33346]},
    748: {"council":[32857,32927,32867],"add":[32958]},
    749: {"part":[32930,32933,32934],"other":[33768]},
    750: {"main":[33515],"add":[34034,34035]},
    751: {"main":[32845],"rescue":[32926,32938]},
    752: {"main":[32865],"add":[32872,32873,32874,32875,32876,32877,32878,32882,32883,32904,33125]},
    753: {"main":[32906],"add":[32916,32918,32919,33202,33203,33228]},
    754: {"phase":[33432,33651,33670],"add":[33836,33855,34057],"main":[33350]},
    755: {"main":[33271],"add":[33488,33524]},
    756: {"main":[33288],"add":[33136,33966,33983,33985,33988],"phase":[33890]},
    757: {"main":[32871],"add":[32955,33052,33089],"object":[32953]},
    3762: {"main":[28194],"object":[28232],"other":[4075,16407,16414,16424,16425]},
  };
  const labels = {main:"本体", phase:"阶段主体", actor:"剧目主体", partner:"首领同伴", guest:"宾客",
    channel:"导魔者", add:"随从", rescue:"救人目标", object:"场景机制", other:"同场杂兵",
    pending:"待核实", council:"议会成员", part:"首领部件"};
  const burstIds = new Set([12042,12472,11129,11958,55342,1719,12292,46924,13877,13750,51690,51713,
    14177,31884,3045,19574,23989,53434,51271,47568,49206,49028,16166,2894,51533,33831,
    53201,50334,47241,47193,1122,18540,34433,20572,33697,26297,2825,32182]);
  function targetLedger(fight) {
    let enc = Number(fight.id);
    if (enc >= 100000) enc -= 100000;
    if (enc === 2444) enc = 652;
    const groups = encounters[enc] || {};
    const roles = new Map();
    for (const [role, ids] of Object.entries(groups)) for (const id of ids) roles.set(id, labels[role]);
    if ((enc >= 652 && enc <= 662) || enc === 3762) {
      for (const id of [14881,184259,184261,16468,16492,4075,16407,16414,16424,16425]) roles.set(id, labels.other);
    }
    const byGuid = new Map();
    function target(guid, name) {
      if (!byGuid.has(guid)) {
        const id = /^(Creature|Vehicle)-/.test(guid) ? Number(guid.split("-")[5]) : 0;
        const role = roles.get(id) || "未归类";
        const display = (name || "未知目标") + (id ? " #" + id : "");
        byGuid.set(guid, {guid, id, role, display, damage:0});
      }
      return byGuid.get(guid);
    }
    return {target, byGuid};
  }

  function columns(line) {
    return (line.match(/"(?:[^"]|"")*"|[^,"]+|(?<=,)(?=,|$)/g) || [])
      .map(value => value.startsWith('"') ? value.slice(1, -1).replaceAll('""', '"') : value);
  }

  function readLine(line) {
    const split = line.indexOf("  ");
    if (split < 0) return null;
    const body = line.slice(split + 2);
    const event = body.slice(0, body.indexOf(","));
    return { stamp: line.slice(0, split), body, event };
  }

  function seconds(stamp) {
    const m = stamp.match(/^(\d+)\/(\d+)(?:\/(\d+))?\s+(\d+):(\d+):(\d+(?:\.\d+)?)/);
    if (!m) return NaN;
    return Date.UTC(Number(m[3] || 2000), Number(m[1]) - 1, Number(m[2]), Number(m[4]), Number(m[5])) / 1000 + Number(m[6]);
  }

  async function scan(file, onLine, progress) {
    const sample = await file.slice(0, 65536).arrayBuffer();
    const replacements = label => (new TextDecoder(label).decode(sample).match(/\uFFFD/g) || []).length;
    const decoder = new TextDecoder(replacements("gb18030") < replacements("utf-8") ? "gb18030" : "utf-8");
    const reader = file.stream().getReader();
    let pending = "", consumed = 0;
    try {
      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        consumed += value.length;
        const lines = (pending + decoder.decode(value, { stream: true })).split("\n");
        pending = lines.pop();
        for (const line of lines) {
          if (onLine(line.replace(/\r$/, "")) === false) return;
        }
        progress?.(consumed / file.size);
        if (progress) await new Promise(resolve => setTimeout(resolve, 0));
      }
      pending += decoder.decode();
      if (pending) onLine(pending.replace(/\r$/, ""));
    } finally {
      await reader.cancel();
      reader.releaseLock();
    }
  }

  async function indexLog(file, progress) {
    const fights = [];
    let format, current;
    await scan(file, raw => {
      const line = readLine(raw);
      if (!line) return;
      if (line.event === "COMBAT_LOG_VERSION") {
        const f = columns(line.body);
        format = f[1] === "9" && f[3] === "1" && /^3\.80\./.test(f[5] || "") ? f[5] : null;
        current = null;
      } else if (line.event === "ENCOUNTER_START") {
        const [, id, name, difficulty] = columns(line.body);
        current = { id, name, difficulty, stamp: line.stamp, from: seconds(line.stamp), format, players: new Map() };
      } else if (current && line.event === "ENCOUNTER_END") {
        const [, id, , difficulty, , killed] = columns(line.body);
        const end = seconds(line.stamp);
        if (id === current.id && difficulty === current.difficulty && end > current.from && current.format) {
          fights.push({ ...current, endStamp: line.stamp, end, killed: killed === "1" });
        }
        current = null;
      } else if (current && /^(?:SPELL|SWING|RANGE)_/.test(line.event)) {
        const actor = line.body.match(/^[^,]+,(Player-[^,]+),("(?:[^"]|"")*"|[^,]+)/);
        if (actor && !current.players.has(actor[1])) current.players.set(actor[1], columns(actor[2])[0]);
      }
    }, progress);
    return fights;
  }

  function damage(f, swing) {
    const base = swing ? 9 : 12;
    if (f.length !== base + (swing ? 28 : 29) || !/^-?\d+$/.test(f[base + 18])) return null;
    const critical = f[base + 25];
    if (!["nil", "0", "1", "false", "true"].includes(critical)) return null;
    return {
      amount: Math.max(0, positive(f[base + 18]) - positive(f[base + 20])) + positive(f[base + 24]),
      critical: critical === "1" || critical === "true",
      owner: f[base] === f[1] ? f[base + 1] : null,
    };
  }

  function windows(events, duration) {
    const result = [];
    let opened = null;
    for (const event of events) {
      if (event.type === "SPELL_AURA_REMOVED") {
        if (opened !== null && event.t > opened) result.push([opened, event.t]);
        opened = null;
      } else if (opened === null) opened = event.t;
    }
    if (opened !== null && duration > opened) result.push([opened, duration]);
    return result;
  }

  function rogueReport(casts, auras, swings, duration) {
    const dance = windows(auras.filter(e => e.id === danceId), duration);
    const sliceEvents = auras.filter(e => sliceIds.has(e.id));
    const slice = windows(sliceEvents, duration);
    const master = windows(auras.filter(e => e.id === masterId), duration);
    // 截日志时可能已预挂切割。首条是刷新或移除时，前段状态无法可靠重建。
    const sliceKnownFrom = sliceEvents[0]?.type === "SPELL_AURA_APPLIED" ? 0 : sliceEvents[0]?.t;
    const eligible = sliceKnownFrom === undefined ? [] : swings.filter(t => t >= sliceKnownFrom);
    const uncovered = eligible.filter(t => !slice.some(([a, b]) => t >= a && t < b));
    return {
      danceCasts: casts.filter(e => e.id === danceId).length,
      sliceKnownFrom, eligible: eligible.length, uncovered,
      dance: dance.map(([from, until]) => ({
        from, until, masterSeconds: master.reduce((sum, [a, b]) => sum + Math.max(0, Math.min(b, until) - Math.max(a, from)), 0),
        ambushes: casts.filter(e => e.t >= from && e.t < until && ambushIds.has(e.id)).length,
      })),
    };
  }

  function combatReport(casts, auras, cleaves, duration) {
    if (!casts.some(e => e.id === 51690 || e.id === 13750) &&
        !auras.some(e => e.id === 51690 || e.id === 13750)) return null;
    return [...combatCooldowns].map(([id, name]) => ({
      name,
      casts: casts.filter(e => e.id === id).map(e => e.t),
      windows: windows(auras.filter(e => e.id === id), duration).map(([from, until]) => {
        const copies = id === 13877 ? cleaves.filter(e => e.t >= from && e.t < until) : [];
        return { from, until, copies: copies.length,
          targets: [...new Map(copies.map(e => [e.guid, e.target])).values()] };
      }),
    }));
  }

  function assassinationReport(casts, auras, duration) {
    const uses = casts.filter(e => envenomIds.has(e.id));
    const events = auras.filter(e => envenomIds.has(e.id));
    if (!uses.length && !events.length) return null;
    let applied = false;
    const refreshes = [];
    for (const event of events) {
      if (event.type === "SPELL_AURA_REMOVED") applied = false;
      else {
        if (applied && event.type === "SPELL_AURA_REFRESH") refreshes.push(event.t);
        applied = true;
      }
    }
    return {
      casts: uses.length,
      seconds: windows(events, duration).reduce((total, [a, b]) => total + b - a, 0),
      events: events.length,
      refreshes,
    };
  }

  async function analyze(file, fight, actor, progress) {
    const skills = new Map(), casts = [], auras = [], swings = [], companions = new Set();
    const cleaves = [], dots = new Map();
    const ledger = targetLedger(fight);
    const incoming = [], deaths = [], bursts = [];
    let pendingBursts = [];
    const samples = new Map();
    function confirmedWindows(dot, events, duration) {
      const observed = samples.get(dot.guid) || [];
      const intervals = windows(events, duration).filter(([, end]) =>
        events.some(e => e.t === end && e.type === "SPELL_AURA_REMOVED"));
      return {
        confirmedSeconds: intervals.reduce((total, [a, b]) => total+b-a, 0),
        samples: observed.length,
        covered: observed.filter(time => intervals.some(([a,b]) => time >= a && time < b)).length,
      };
    }
    let active = false, complete = false, unsupported = 0, dancing = false;

    function dotRow(f) {
      const id = Number(f[9]);
      const key = f[5] + ":" + id;
      if (!dots.has(key)) dots.set(key, {
        target: f[6], guid: f[5], id, name: shadowDots.get(id), auras: [], hits: 0, damage: 0,
      });
      return dots.get(key);
    }
    await scan(file, raw => {
      if (complete) return;
      const line = readLine(raw);
      if (!line) return;
      if (line.event === "ENCOUNTER_START") {
        active = line.stamp === fight.stamp && columns(line.body)[1] === fight.id;
        return;
      }
      if (!active) return;
      if (line.event === "ENCOUNTER_END") {
        complete = line.stamp === fight.endStamp;
        return false;
      }
      // 每个单位每秒取首个友方玩家直伤命中。无命中的秒不假定可打，也不计作漏补。
      const own = line.body.includes(actor) || isCompanion(line.body.split(",", 2)[1]);
      const direct = line.event === "SWING_DAMAGE" || line.event === "RANGE_DAMAGE" || line.event === "SPELL_DAMAGE";
      if (!own && !direct) return;
      const { event } = line;
      if (!(damageTypes.has(event) || missTypes.has(event) || auraTypes.has(event) ||
          event === "SPELL_CAST_SUCCESS" || event === "SPELL_SUMMON" || event === "UNIT_DIED")) return;
      const f = columns(line.body);
      const t = seconds(line.stamp) - fight.from;
      if (!Number.isFinite(t) || t < 0 || t > fight.end - fight.from) return;
      if (direct && f[1].startsWith("Player-") && (Number(f[3]) & 0x10) && isEnemy(f[7])) {
        let times = samples.get(f[5]);
        if (!times) samples.set(f[5], times=[]);
        if (!times.length || Math.floor(times[times.length-1]) !== Math.floor(t)) {
          const confirmed = damage(f,event==="SWING_DAMAGE");
          if (confirmed && confirmed.amount>0) times.push(t);
        }
      }
      if (!own) return;
      if (f[5] === actor && damageTypes.has(event)) {
        const swing = event.startsWith("SWING_");
        const hit = damage(f, swing);
        if (hit) {
          incoming.push({t, source:f[2], name:swing ? "近战普攻" : f[10], amount:positive(f[swing ? 27 : 30])});
          if (incoming.length > 3) incoming.shift();
        }
      }
      if (event === "UNIT_DIED" && f[5] === actor) {
        deaths.push({t, hits:incoming.splice(0)});
        pendingBursts = [];
      }
      if (event === "SPELL_CAST_SUCCESS" && f[1] === actor && burstIds.has(Number(f[9]))) {
        const action = {t, name:f[10], direct:isEnemy(f[7]) ? ledger.target(f[5], f[6]) : null};
        bursts.push(action);
        pendingBursts.push(action);
      }
      if (event === "SPELL_SUMMON" && f[1] === actor && isCompanion(f[5])) companions.add(f[5]);
      if (event === "SPELL_CAST_SUCCESS" && f[1] === actor) casts.push({ t, id: Number(f[9]), name: f[10], target: f[6] });
      if (auraTypes.has(event) && f[5] === actor) {
        const id = Number(f[9]);
        if (f[1] === actor || wreathIds.has(id)) {
          auras.push({ t, id, type: event, name: f[10] });
          if (id === danceId) dancing = event !== "SPELL_AURA_REMOVED";
        }
      }
      if (!isEnemy(f[7])) return;
      if (f[1] === actor && auraTypes.has(event) && shadowDots.has(Number(f[9]))) {
        dotRow(f).auras.push({ t, type: event });
      }
      if (!(damageTypes.has(event) || missTypes.has(event))) return;
      const swing = event.startsWith("SWING_");
      const missed = missTypes.has(event);
      const hit = missed ? null : damage(f, swing);
      const pet = isCompanion(f[1]) && (companions.has(f[1]) || hit?.owner === actor);
      if (f[1] !== actor && !pet) return;
      if (!missed && !hit) { unsupported++; return; }
      if (pet) companions.add(f[1]);
      const periodic = event.includes("PERIODIC");
      const name = swing ? "近战普攻" : f[10];
      const mark = !pet && !swing && dancing && ambushIds.has(Number(f[9]));
      const key = JSON.stringify([swing ? 0 : f[9], periodic, pet, mark]);
      if (!skills.has(key)) skills.set(key, { key, name, periodic, pet, dance: mark, damage: 0, hits: 0, crits: 0, misses: 0 });
      const row = skills.get(key);
      if (missed) {
        row.misses++;
        if (f[swing ? 9 : 12] === "ABSORB") {
          const amount = positive(f[swing ? 11 : 14]);
          row.damage += amount;
          ledger.target(f[5], f[6]).damage += amount;
        }
        return;
      }
      if (f[1] === actor && !swing && Number(f[9]) === bladeFlurryDamage) {
        cleaves.push({ t, guid: f[5], target: f[6] });
      }
      if (f[1] === actor && periodic && shadowDots.has(Number(f[9]))) {
        const dot = dotRow(f);
        dot.hits++;
        dot.damage += hit.amount;
      }
      row.damage += hit.amount;
      const victim = ledger.target(f[5], f[6]);
      victim.damage += hit.amount;
      if (pendingBursts.length && !pet && !periodic && hit.amount > 0 &&
          (swing || event === "SPELL_DAMAGE" || event === "RANGE_DAMAGE")) {
        for (const action of pendingBursts) if (t - action.t <= 4) action.next = victim;
        pendingBursts = [];
      }
      row.hits++;
      if (hit.critical) row.crits++;
      if (swing && f[1] === actor) swings.push(t);
    }, progress);
    const duration = fight.end - fight.from;
    const sorted = [...skills.values()].sort((a, b) => b.damage - a.damage);
    const isAran = ["658", "100658"].includes(fight.id) || ["埃兰之影", "Shade of Aran"].includes(fight.name);
    const wreath = isAran ? [...wreathIds].flatMap(id => windows(auras.filter(e => e.id === id), duration)) : [];
    const wreathSteps = casts.filter(e => e.id === shadowstepId && wreath.some(([a, b]) => e.t >= a && e.t < b));
    return {
      wreathSteps,
      bursts, deaths,
      targets: [...ledger.byGuid.values()].filter(row => row.damage > 0).sort((a,b) => b.damage-a.damage),
      combat: combatReport(casts, auras, cleaves, duration),
      assassination: assassinationReport(casts, auras, duration),
      shadow: [...dots.values()].map(({ auras: events, ...dot }) => ({
        ...dot, first: events.find(e => e.type !== "SPELL_AURA_REMOVED")?.t,
        // 只累计有移除事件收尾的窗口，避免把落地、免疫或摘掉后的未知时段算作覆盖。
        ...confirmedWindows(dot, events, duration),
      })).sort((a, b) => b.damage - a.damage),
      skills: sorted, casts, auras, unsupported, complete, duration,
      damage: sorted.reduce((sum, row) => sum + row.damage, 0),
      rogue: casts.some(e => e.id === danceId) || auras.some(e => e.id === danceId)
        ? rogueReport(casts, auras, swings, duration) : null,
    };
  }

  function interval(success, n) {
    const p = success / n, z2 = 1.96 ** 2;
    const middle = p + z2 / (2 * n);
    const gap = 1.96 * Math.sqrt((p * (1 - p) + z2 / (4 * n)) / n);
    return [(middle - gap) / (1 + z2 / n), (middle + gap) / (1 + z2 / n)];
  }

  function compareCrit(row, reference) {
    if (!reference || row.hits < 30 || reference.hits < 30) return "样本不足";
    const [low, high] = interval(row.crits, row.hits);
    const [refLow, refHigh] = interval(reference.crits, reference.hits);
    if (low > refHigh) return "偏脸好 · 实测暴击偏高";
    if (high < refLow) return "偏脸差 · 实测暴击偏低";
    return "未见明显差异";
  }

  const api = { indexLog, analyze, compareCrit };
  if (typeof module !== "undefined") module.exports = api;
  else globalThis.LiuyueReview = api;
})();
