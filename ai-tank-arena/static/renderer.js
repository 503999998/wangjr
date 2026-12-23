/**
 * AI 坦克动荡 Canvas 渲染器：负责迷宫预览与完整回放动画渲染（墙体/缩圈/子弹尾迹/击杀闪框）。
 */
window.TankArenaRenderer = (() => {
  const DEFAULT_COLORS = [
    "#38bdf8", "#f87171", "#4ade80", "#facc15",
    "#c084fc", "#fb923c", "#2dd4bf", "#f472b6",
  ];

  function drawMapPreview(canvas, mapData, slotColors = DEFAULT_COLORS) {
    if (!canvas || !mapData) return;
    const ctx = canvas.getContext("2d");
    const pad = 16;
    canvas.width = Math.round(mapData.width + pad * 2);
    canvas.height = Math.round(mapData.height + pad * 2);

    ctx.fillStyle = "#020617";
    ctx.fillRect(0, 0, canvas.width, canvas.height);

    ctx.save();
    ctx.translate(pad, pad);

    // 淡网格底纹
    ctx.strokeStyle = "rgba(148, 163, 184, 0.08)";
    ctx.lineWidth = 1;
    const cs = mapData.cell_size || 80;
    for (let x = 0; x <= mapData.width; x += cs) {
      ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, mapData.height); ctx.stroke();
    }
    for (let y = 0; y <= mapData.height; y += cs) {
      ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(mapData.width, y); ctx.stroke();
    }

    // 缩圈中心提示
    if (mapData.zone && mapData.zone.enabled) {
      const [zx, zy] = mapData.zone.center;
      ctx.strokeStyle = "rgba(248, 113, 113, 0.55)";
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      ctx.arc(zx, zy, 18, 0, Math.PI * 2);
      ctx.stroke();
      ctx.beginPath();
      ctx.moveTo(zx - 10, zy); ctx.lineTo(zx + 10, zy);
      ctx.moveTo(zx, zy - 10); ctx.lineTo(zx, zy + 10);
      ctx.stroke();
    }

    // 迷宫墙体
    ctx.strokeStyle = "#cbd5e1";
    ctx.lineWidth = 4;
    ctx.lineCap = "round";
    for (const w of mapData.walls) {
      ctx.beginPath();
      ctx.moveTo(w[0], w[1]);
      ctx.lineTo(w[2], w[3]);
      ctx.stroke();
    }

    // 出生点与初始朝向
    const tr = (mapData.rules && mapData.rules.tank_radius) || 11.5;
    for (let i = 0; i < (mapData.spawns || []).length; i++) {
      const sp = mapData.spawns[i];
      const col = slotColors[i % slotColors.length];
      drawTankBody(ctx, sp.x, sp.y, sp.angle, tr, col, true, `#${i + 1}`);
    }

    ctx.restore();
  }

  function drawTankBody(ctx, x, y, angle, radius, color, alive, label) {
    ctx.save();
    ctx.translate(x, y);

    if (!alive) {
      // 阵亡残骸
      ctx.fillStyle = "rgba(71, 85, 105, 0.45)";
      ctx.beginPath();
      ctx.arc(0, 0, radius * 0.85, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = "#ef4444";
      ctx.lineWidth = 2.2;
      const d = radius * 0.55;
      ctx.beginPath();
      ctx.moveTo(-d, -d); ctx.lineTo(d, d);
      ctx.moveTo(d, -d); ctx.lineTo(-d, d);
      ctx.stroke();
      ctx.restore();
      return;
    }

    ctx.save();
    ctx.rotate(angle);

    // 履带
    ctx.fillStyle = "#0f172a";
    ctx.fillRect(-radius * 0.95, -radius * 0.95, radius * 1.9, radius * 0.42);
    ctx.fillRect(-radius * 0.95, radius * 0.53, radius * 1.9, radius * 0.42);

    // 车体
    ctx.fillStyle = color;
    ctx.strokeStyle = "#f8fafc";
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.roundRect(-radius * 0.82, -radius * 0.65, radius * 1.64, radius * 1.3, 4);
    ctx.fill();
    ctx.stroke();

    // 炮管
    ctx.fillStyle = "#e2e8f0";
    ctx.fillRect(0, -3.2, radius * 1.32, 6.4);

    // 炮塔盖
    ctx.fillStyle = "#0f172a";
    ctx.beginPath();
    ctx.arc(0, 0, radius * 0.36, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();

    // 名称标签
    if (label) {
      ctx.font = "bold 12px 'Microsoft YaHei', sans-serif";
      ctx.textAlign = "center";
      ctx.fillStyle = "#f8fafc";
      ctx.fillText(label, 0, -radius - 7);
    }
    ctx.restore();
  }

  function renderReplayFrame(canvas, replay, frameIdx) {
    if (!canvas || !replay || !replay.frames || !replay.frames.length) return;
    const mapData = replay.map;
    const frame = replay.frames[Math.max(0, Math.min(frameIdx, replay.frames.length - 1))];
    const ctx = canvas.getContext("2d");

    const pad = 22;
    const targetW = Math.round(mapData.width + pad * 2);
    const targetH = Math.round(mapData.height + pad * 2);
    if (canvas.width !== targetW || canvas.height !== targetH) {
      canvas.width = targetW;
      canvas.height = targetH;
    }

    // 选手元数据映射（颜色、名称）
    const metaById = {};
    (replay.rankings || []).forEach((r, idx) => {
      metaById[r.id] = {
        name: r.display_name || r.id,
        color: r.color || DEFAULT_COLORS[idx % DEFAULT_COLORS.length],
      };
    });

    ctx.fillStyle = "#020617";
    ctx.fillRect(0, 0, canvas.width, canvas.height);

    ctx.save();
    ctx.translate(pad, pad);

    // 地板网格
    const cs = mapData.cell_size || 80;
    ctx.fillStyle = "#081022";
    ctx.fillRect(0, 0, mapData.width, mapData.height);
    ctx.strokeStyle = "rgba(148, 163, 184, 0.08)";
    ctx.lineWidth = 1;
    for (let x = 0; x <= mapData.width; x += cs) {
      ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, mapData.height); ctx.stroke();
    }
    for (let y = 0; y <= mapData.height; y += cs) {
      ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(mapData.width, y); ctx.stroke();
    }

    // 缩圈毒区（使用 evenodd 在安全圆外铺一层红雾）
    if (mapData.zone && mapData.zone.enabled) {
      const [zx, zy] = mapData.zone.center;
      const zr = frame.zr || mapData.zone.initial_radius;
      if (frame.phase === "shrinking") {
        ctx.save();
        ctx.fillStyle = "rgba(239, 68, 68, 0.24)";
        ctx.beginPath();
        ctx.rect(0, 0, mapData.width, mapData.height);
        ctx.arc(zx, zy, Math.max(1, zr), 0, Math.PI * 2, true);
        ctx.fill("evenodd");

        ctx.strokeStyle = "#ef4444";
        ctx.lineWidth = 2.6;
        ctx.beginPath();
        ctx.arc(zx, zy, Math.max(1, zr), 0, Math.PI * 2);
        ctx.stroke();
        ctx.restore();
      } else {
        // 正常阶段淡淡标出未来缩圈中心
        ctx.strokeStyle = "rgba(248, 113, 113, 0.28)";
        ctx.setLineDash([4, 4]);
        ctx.lineWidth = 1.2;
        ctx.beginPath();
        ctx.arc(zx, zy, 20, 0, Math.PI * 2);
        ctx.stroke();
        ctx.setLineDash([]);
      }
    }

    // 迷宫墙体（双层描边提升立体感）
    ctx.lineCap = "round";
    ctx.strokeStyle = "#334155";
    ctx.lineWidth = 6.5;
    for (const w of mapData.walls) {
      ctx.beginPath(); ctx.moveTo(w[0], w[1]); ctx.lineTo(w[2], w[3]); ctx.stroke();
    }
    ctx.strokeStyle = "#e2e8f0";
    ctx.lineWidth = 3.2;
    for (const w of mapData.walls) {
      ctx.beginPath(); ctx.moveTo(w[0], w[1]); ctx.lineTo(w[2], w[3]); ctx.stroke();
    }

    // 子弹尾迹与本体（结合前几帧位置画尾迹）
    const prevFrames = [];
    for (let k = Math.max(0, frameIdx - 4); k < frameIdx; k++) {
      prevFrames.push(replay.frames[k]);
    }
    const br = (mapData.rules && mapData.rules.bullet_radius) || 3.5;
    for (const b of (frame.bullets || [])) {
      const m = metaById[b.o] || { color: "#fde047" };
      // 简单速度反向尾迹
      const spd = Math.hypot(b.vx, b.vy) || 1;
      const tx = b.x - (b.vx / spd) * 14;
      const ty = b.y - (b.vy / spd) * 14;
      ctx.strokeStyle = m.color;
      ctx.globalAlpha = 0.5;
      ctx.lineWidth = br * 1.4;
      ctx.beginPath();
      ctx.moveTo(tx, ty);
      ctx.lineTo(b.x, b.y);
      ctx.stroke();
      ctx.globalAlpha = 1.0;

      ctx.fillStyle = "#ffffff";
      ctx.beginPath();
      ctx.arc(b.x, b.y, br, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = m.color;
      ctx.lineWidth = 1.6;
      ctx.stroke();
    }

    // 绘制坦克
    const tr = (mapData.rules && mapData.rules.tank_radius) || 11.5;
    for (const t of (frame.tanks || [])) {
      const m = metaById[t.id] || { name: t.id, color: "#38bdf8" };
      const label = `${m.name} (${t.k}杀)`;
      drawTankBody(ctx, t.x, t.y, t.a, tr, m.color, t.alive, label);
    }

    // 近期击杀/自杀爆炸特效与悬浮提示（前后 45 ticks 内可见）
    const curTick = frame.tick;
    for (const ev of (replay.events || [])) {
      if (ev.x == null || ev.y == null) continue;
      const dtTicks = curTick - ev.tick;
      if (dtTicks >= 0 && dtTicks <= 45) {
        const prog = dtTicks / 45;
        const alpha = 1.0 - prog;
        ctx.save();
        ctx.globalAlpha = alpha;
        ctx.strokeStyle = ev.type === "suicide" ? "#facc15" : "#ef4444";
        ctx.lineWidth = 3 * (1 - prog * 0.5);
        ctx.beginPath();
        ctx.arc(ev.x, ev.y, 12 + prog * 34, 0, Math.PI * 2);
        ctx.stroke();

        const killerName = ev.killer && metaById[ev.killer] ? metaById[ev.killer].name : "";
        const victimName = ev.victim && metaById[ev.victim] ? metaById[ev.victim].name : "";
        let banner = "";
        if (ev.type === "suicide") banner = `${victimName} 反弹自杀!`;
        else if (ev.type === "zone_kill") banner = `${victimName} 圈外淘汰!`;
        else if (ev.type === "kill") banner = ev.posthumous ? `尸体抢人头! ${killerName} 击杀 ${victimName}` : `${killerName} 击杀 ${victimName}`;

        if (banner) {
          ctx.font = "bold 13px 'Microsoft YaHei', sans-serif";
          ctx.textAlign = "center";
          ctx.fillStyle = "#fde047";
          ctx.fillText(banner, ev.x, ev.y - 18 - prog * 18);
        }
        ctx.restore();
      }
    }

    ctx.restore();
  }

  function renderLiveFrame(canvas, mapData, frame, metaById, events, humanId, mousePos) {
    if (!canvas || !mapData || !frame) return;
    // 复用回放帧渲染核心，再叠加玩家高亮圈与鼠标准星
    const fakeReplay = {
      map: mapData,
      frames: [frame],
      events: events || [],
      rankings: Object.entries(metaById || {}).map(([id, m]) => ({
        id,
        display_name: m.display_name || id,
        color: m.color || "#38bdf8",
      })),
    };
    renderReplayFrame(canvas, fakeReplay, 0);

    const ctx = canvas.getContext("2d");
    const pad = 22;
    ctx.save();
    ctx.translate(pad, pad);

    const me = (frame.tanks || []).find((t) => t.id === humanId);
    if (me && me.alive) {
      const tr = (mapData.rules && mapData.rules.tank_radius) || 11.5;
      // 玩家自身醒目外环
      ctx.strokeStyle = "rgba(250, 204, 21, 0.85)";
      ctx.lineWidth = 2;
      ctx.setLineDash([4, 3]);
      ctx.beginPath();
      ctx.arc(me.x, me.y, tr + 7, 0, Math.PI * 2);
      ctx.stroke();
      ctx.setLineDash([]);

      // 辅助虚线瞄准线与准星
      if (mousePos && Number.isFinite(mousePos.x) && Number.isFinite(mousePos.y)) {
        ctx.strokeStyle = "rgba(56, 189, 248, 0.35)";
        ctx.lineWidth = 1.4;
        ctx.setLineDash([5, 5]);
        ctx.beginPath();
        ctx.moveTo(me.x, me.y);
        ctx.lineTo(mousePos.x, mousePos.y);
        ctx.stroke();
        ctx.setLineDash([]);

        ctx.strokeStyle = "#fde047";
        ctx.lineWidth = 1.8;
        ctx.beginPath();
        ctx.arc(mousePos.x, mousePos.y, 9, 0, Math.PI * 2);
        ctx.stroke();
        ctx.beginPath();
        ctx.moveTo(mousePos.x - 14, mousePos.y); ctx.lineTo(mousePos.x - 5, mousePos.y);
        ctx.moveTo(mousePos.x + 5, mousePos.y); ctx.lineTo(mousePos.x + 14, mousePos.y);
        ctx.moveTo(mousePos.x, mousePos.y - 14); ctx.lineTo(mousePos.x, mousePos.y - 5);
        ctx.moveTo(mousePos.x, mousePos.y + 5); ctx.lineTo(mousePos.x, mousePos.y + 14);
        ctx.stroke();
      }
    }
    ctx.restore();
  }

  return {
    DEFAULT_COLORS,
    drawMapPreview,
    renderReplayFrame,
    renderLiveFrame,
  };
})();
