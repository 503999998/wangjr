/**
 * AI 坦克动荡脚本擂台前端交互（Phase 3：2–8 槽位手动/API 混编、localStorage BYOK、SSE 进度与 5 分钟倒计时）。
 */
(() => {
  const COLORS = window.TankArenaRenderer.DEFAULT_COLORS;
  const STORAGE_KEY = "tank_arena_slot_configs_v1";

  const state = {
    currentMap: null,
    currentPrompt: "",
    builtinBots: [],
    apiPresets: [],
    slots: [],
    activeJobId: null,
    activeEventSource: null,
    countdownEndMs: 0,
    countdownTimer: null,
    liveWs: null,
    liveMap: null,
    liveMeta: {},
    liveHumanId: null,
    liveEvents: [],
    liveLastFrame: null,
    liveMouse: { x: 400, y: 320, lmb: false, rmb: false, mmb: false, kb_move: 0 },
    liveInputLastSend: 0,
    replay: null,
    playing: false,
    frameFloat: 0,
    speed: 1,
    lastRafTs: 0,
  };

  function showToast(msg) {
    const el = document.getElementById("toast");
    el.textContent = msg;
    el.classList.add("show");
    clearTimeout(el._timer);
    el._timer = setTimeout(() => el.classList.remove("show"), 2800);
  }

  function loadSavedSlotConfigs() {
    try {
      return JSON.parse(localStorage.getItem(STORAGE_KEY) || "{}");
    } catch (_e) {
      return {};
    }
  }

  function persistSlotConfigs() {
    const map = loadSavedSlotConfigs();
    for (const s of state.slots) {
      map[s.slot_id] = {
        display_name: s.display_name,
        source_mode: s.source_mode,
        api_config: s.api_config,
      };
    }
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(map));
    } catch (_e) {}
  }

  window.switchView = function switchView(name) {
    document.getElementById("viewLobby").classList.toggle("active", name === "lobby");
    document.getElementById("viewLive").classList.toggle("active", name === "live");
    document.getElementById("viewReplay").classList.toggle("active", name === "replay");
    document.getElementById("tabLobby").classList.toggle("active", name === "lobby");
    document.getElementById("tabLive").classList.toggle("active", name === "live");
    document.getElementById("tabReplay").classList.toggle("active", name === "replay");
    if (name === "replay" && state.replay) {
      renderCurrentFrame();
    }
  };

  function initSlots(count) {
    const prev = state.slots;
    const saved = loadSavedSlotConfigs();
    const next = [];
    for (let i = 0; i < count; i++) {
      const sid = `tank_${i + 1}`;
      if (prev[i]) {
        next.push(prev[i]);
      } else {
        const mem = saved[sid] || {};
        const apiCfg = mem.api_config || {
          base_url: "http://127.0.0.1:11434/v1",
          model: "qwen3.5:4b",
          api_key: "",
          proxy: "",
        };
        const modeInit = mem.source_mode === "api" ? "api" : (mem.source_mode === "human" ? "human" : "manual");
        next.push({
          slot_id: sid,
          display_name: mem.display_name || (modeInit === "human" ? "玩家鼠标" : `坦克 ${i + 1}`),
          source_mode: modeInit,
          status: modeInit === "human" ? "ready" : "empty",
          status_badge: modeInit === "human" ? "[玩家鼠标]" : (modeInit === "api" ? "[API]" : "[手动导入]"),
          color: COLORS[i % COLORS.length],
          raw_code: "",
          cleaned_code: "",
          error: "",
          progress_detail: "",
          chars: 0,
          elapsed_sec: 0,
          avg_ms: 0,
          manual_time_sec: "",
          show_key: false,
          api_config: {
            base_url: apiCfg.base_url || "",
            model: apiCfg.model || "",
            api_key: apiCfg.api_key || "",
            proxy: apiCfg.proxy || "",
          },
        });
      }
    }
    state.slots = next;
    renderSlots();
  }

  function renderSlots() {
    const container = document.getElementById("slotsContainer");
    container.innerHTML = "";

    const botOpts = state.builtinBots
      .map((b) => `<option value="${b.id}">载入靶机: ${b.name}</option>`)
      .join("");
    const presetOpts = state.apiPresets
      .map((p, i) => `<option value="${i}">${escapeHtml(p.label)}</option>`)
      .join("");

    state.slots.forEach((slot, idx) => {
      const card = document.createElement("div");
      card.className = "slot-card";
      card.style.borderTopColor = slot.color;

      // 拖拽 .py 文件支持
      card.addEventListener("dragover", (e) => {
        e.preventDefault();
        card.classList.add("drop-hover");
      });
      card.addEventListener("dragleave", () => card.classList.remove("drop-hover"));
      card.addEventListener("drop", async (e) => {
        e.preventDefault();
        card.classList.remove("drop-hover");
        const file = e.dataTransfer.files && e.dataTransfer.files[0];
        if (!file) return;
        slot.source_mode = "manual";
        slot.raw_code = await file.text();
        if (slot.display_name.startsWith("坦克 ")) {
          slot.display_name = file.name.replace(/\.py$/i, "");
        }
        slot.status = "empty";
        slot.error = "";
        persistSlotConfigs();
        renderSlots();
        await validateSlot(idx);
      });

      const statusLabelMap = {
        empty: "未就绪",
        generating: `生成中 (${slot.chars}字 · ${slot.elapsed_sec}s)`,
        validating: "沙盒校验中...",
        ready: `已就绪 ${slot.avg_ms ? `(${slot.avg_ms}ms)` : ""}`,
        SYN: "语法/契约错误 (SYN)",
        TLE: "超时未交卷 (TLE)",
        ERR: "接口异常 (ERR)",
      };
      const pillText = statusLabelMap[slot.status] || slot.status;
      const isFailed = slot.status === "SYN" || slot.status === "TLE" || slot.status === "ERR";

      const apiSection = slot.source_mode === "human" ? `
        <div class="human-card-box">
          <div><strong>纯鼠标自动跟随参战已就绪（无需代码）</strong></div>
          <div>• <strong>移动鼠标</strong>：无需按键，鼠标在哪坦克就自动转向并开过去（靠近停稳）</div>
          <div>• <strong>左键点击/长按</strong>：开火（同样 5 发上限与 0.28s 冷却）</div>
          <div>• <strong>右键按住</strong>：原地刹车架枪 &nbsp;|&nbsp; <strong>中键</strong>：后退</div>
        </div>
      ` : (slot.source_mode === "api" ? `
        <div class="api-grid">
          <select class="full" data-field="preset">${presetOpts}</select>
          <input type="text" data-field="base_url" placeholder="Base URL (如 https://api.deepseek.com/v1)" value="${escapeHtml(slot.api_config.base_url)}" />
          <input type="text" data-field="model" placeholder="Model (如 deepseek-chat / qwen3.5:4b)" value="${escapeHtml(slot.api_config.model)}" />
          <div class="key-wrap">
            <input type="${slot.show_key ? "text" : "password"}" data-field="api_key" placeholder="API Key（仅存 localStorage，Ollama 可留空）" value="${escapeHtml(slot.api_config.api_key)}" />
            <button data-field="toggleKey" style="padding:3px 7px;font-size:11px;">${slot.show_key ? "隐藏" : "显示"}</button>
          </div>
          <input class="full" type="text" data-field="proxy" placeholder="可选本地代理（如 127.0.0.1:7890，直连留空）" value="${escapeHtml(slot.api_config.proxy || "")}" />
        </div>
      ` : `
        <div class="slot-tools">
          <select data-field="builtin" style="flex:1;min-width:125px;">
            <option value="">— 一键载入靶机 —</option>
            ${botOpts}
          </select>
          <label style="cursor:pointer;padding:5px 8px;background:#162036;border:1px solid #334155;border-radius:6px;font-size:12px;">
            导入 .py
            <input type="file" accept=".py,.txt" style="display:none;" data-field="file" />
          </label>
          <input type="number" data-field="manual_time" placeholder="自报秒" title="宽松模式下可选填自报用时(秒)" value="${escapeHtml(slot.manual_time_sec)}" style="width:66px;padding:4px 6px;font-size:12px;" />
          <button data-field="validate" class="accent">校验</button>
        </div>
      `);

      const msgClass = slot.status === "ready" ? "ok" : (slot.error ? "err" : (slot.status === "generating" ? "info" : ""));
      const msgText = slot.source_mode === "human"
        ? "[玩家鼠标] 点击下方启动按钮将进入 60Hz 实时交互战场"
        : (slot.error
          || slot.progress_detail
          || (slot.status === "ready" ? `${slot.status_badge} 已通过 AST 安全与 10 帧沙盒空跑` : (slot.source_mode === "api" ? "点击下方「发图开赛」并发流式生成脚本" : "粘贴完整代码或拖入 .py 后点校验")));

      card.innerHTML = `
        <div class="slot-head">
          <span class="slot-dot" style="background:${slot.color}"></span>
          <input type="text" value="${escapeHtml(slot.display_name)}" data-field="name" />
          <select data-field="mode" style="padding:4px 6px;font-size:12px;">
            <option value="manual" ${slot.source_mode === "manual" ? "selected" : ""}>手动导入</option>
            <option value="api" ${slot.source_mode === "api" ? "selected" : ""}>API 自动</option>
            <option value="human" ${slot.source_mode === "human" ? "selected" : ""}>玩家鼠标操控</option>
          </select>
          <span class="pill ${slot.status}">${escapeHtml(pillText)}</span>
        </div>
        ${apiSection}
        ${slot.source_mode === "human" ? "" : `<textarea class="slot-code" data-field="code" placeholder="${slot.source_mode === "api" ? "API 流式生成通过后将自动填入此处的 Python 脚本（可查看或切手动修改）..." : "粘贴完整 Python 代码（含 Markdown 围栏可自动剥离），或直接拖入 .py 文件..."}">${escapeHtml(slot.raw_code)}</textarea>`}
        <div class="slot-msg ${msgClass}">
          <span style="flex:1;min-width:120px;overflow:hidden;text-overflow:ellipsis;">${escapeHtml(msgText)}</span>
          <div style="display:flex;gap:5px;flex-shrink:0;">
            ${slot.error ? `<button data-field="copyErr" style="padding:2px 6px;font-size:11px;">复制报错</button>` : ""}
            ${(slot.source_mode === "api" && isFailed) ? `<button data-field="switchManual" class="warn" style="padding:2px 7px;font-size:11px;">切手动补救</button>` : ""}
            ${(slot.source_mode === "api" && slot.status !== "generating") ? `<button data-field="runSingleApi" style="padding:2px 7px;font-size:11px;">单槽生成</button>` : ""}
          </div>
        </div>
      `;

      // 事件绑定
      card.querySelector('[data-field="name"]').addEventListener("input", (e) => {
        slot.display_name = e.target.value;
        persistSlotConfigs();
      });
      card.querySelector('[data-field="mode"]').addEventListener("change", (e) => {
        const nextMode = e.target.value;
        // 保证同一局最多只有 1 个本地鼠标玩家槽位
        if (nextMode === "human") {
          for (const other of state.slots) {
            if (other !== slot && other.source_mode === "human") {
              other.source_mode = "manual";
              other.status = other.cleaned_code ? "ready" : "empty";
              other.status_badge = "[手动导入]";
            }
          }
          slot.source_mode = "human";
          slot.status = "ready";
          slot.status_badge = "[玩家鼠标]";
          if (slot.display_name.startsWith("坦克 ")) slot.display_name = "玩家鼠标";
        } else {
          slot.source_mode = nextMode;
          slot.status = slot.cleaned_code ? "ready" : "empty";
          slot.status_badge = nextMode === "api" ? "[API]" : "[手动导入]";
          if (slot.display_name === "玩家鼠标") slot.display_name = `坦克 ${idx + 1}`;
        }
        slot.error = "";
        slot.progress_detail = "";
        persistSlotConfigs();
        renderSlots();
      });
      const codeEl = card.querySelector('[data-field="code"]');
      if (codeEl) {
        codeEl.addEventListener("input", (e) => {
          slot.raw_code = e.target.value;
          if (slot.status === "ready") {
            slot.status = "empty";
            updateLaunchSummary();
          }
        });
      }

      if (slot.source_mode === "api") {
        card.querySelector('[data-field="preset"]').addEventListener("change", (e) => {
          const p = state.apiPresets[Number(e.target.value)];
          if (!p || !p.base_url) return;
          slot.api_config.base_url = p.base_url;
          slot.api_config.model = p.model;
          slot.display_name = p.model.split("/").pop();
          persistSlotConfigs();
          renderSlots();
        });
        card.querySelector('[data-field="base_url"]').addEventListener("input", (e) => {
          slot.api_config.base_url = e.target.value;
          persistSlotConfigs();
        });
        card.querySelector('[data-field="model"]').addEventListener("input", (e) => {
          slot.api_config.model = e.target.value;
          persistSlotConfigs();
        });
        card.querySelector('[data-field="api_key"]').addEventListener("input", (e) => {
          slot.api_config.api_key = e.target.value;
          persistSlotConfigs();
        });
        card.querySelector('[data-field="proxy"]').addEventListener("input", (e) => {
          slot.api_config.proxy = e.target.value;
          persistSlotConfigs();
        });
        card.querySelector('[data-field="toggleKey"]').addEventListener("click", () => {
          slot.show_key = !slot.show_key;
          renderSlots();
        });
      } else if (slot.source_mode === "manual") {
        card.querySelector('[data-field="builtin"]').addEventListener("change", async (e) => {
          const found = state.builtinBots.find((b) => b.id === e.target.value);
          if (!found) return;
          slot.raw_code = found.code;
          slot.display_name = found.name;
          slot.status = "empty";
          slot.error = "";
          persistSlotConfigs();
          renderSlots();
          await validateSlot(idx);
        });
        card.querySelector('[data-field="file"]').addEventListener("change", async (e) => {
          const file = e.target.files && e.target.files[0];
          if (!file) return;
          slot.raw_code = await file.text();
          if (slot.display_name.startsWith("坦克 ")) {
            slot.display_name = file.name.replace(/\.py$/i, "");
          }
          renderSlots();
          await validateSlot(idx);
        });
        card.querySelector('[data-field="manual_time"]').addEventListener("input", (e) => {
          slot.manual_time_sec = e.target.value;
          if (slot.status === "ready") {
            slot.status_badge = slot.manual_time_sec ? `[手动导入 · ${slot.manual_time_sec}s]` : "[手动导入]";
          }
        });
        card.querySelector('[data-field="validate"]').addEventListener("click", () => validateSlot(idx));
      }

      const copyErrBtn = card.querySelector('[data-field="copyErr"]');
      if (copyErrBtn) {
        copyErrBtn.addEventListener("click", () => {
          navigator.clipboard.writeText(slot.error);
          showToast("已复制报错信息，可直接贴回 AI 修稿");
        });
      }
      const swManualBtn = card.querySelector('[data-field="switchManual"]');
      if (swManualBtn) {
        swManualBtn.addEventListener("click", () => {
          slot.source_mode = "manual";
          slot.status = "empty";
          slot.error = "";
          slot.progress_detail = "已切换为手动补救模式，请粘贴脚本并点校验";
          persistSlotConfigs();
          renderSlots();
        });
      }
      const singleApiBtn = card.querySelector('[data-field="runSingleApi"]');
      if (singleApiBtn) {
        singleApiBtn.addEventListener("click", () => startApiGeneration([slot]));
      }

      container.appendChild(card);
    });

    updateLaunchSummary();
  }

  function updateLaunchSummary() {
    const readyCnt = state.slots.filter((s) => s.status === "ready").length;
    const apiCnt = state.slots.filter((s) => s.source_mode === "api").length;
    const humanCnt = state.slots.filter((s) => s.source_mode === "human").length;
    const manualCnt = state.slots.length - apiCnt - humanCnt;
    document.getElementById("launchSummary").textContent =
      `已就绪 ${readyCnt}/${state.slots.length}（玩家 ${humanCnt} + 手动 ${manualCnt} + API ${apiCnt}）`;
    document.getElementById("btnDispatchApi").disabled = (apiCnt === 0 || Boolean(state.activeJobId));
    document.getElementById("btnStartMatch").textContent =
      humanCnt > 0 ? "进入实时人机对战（鼠标操控）" : "启动 150s 对战并看回放";
  }

  async function validateSlot(idx) {
    const slot = state.slots[idx];
    if (!slot.raw_code.trim()) {
      slot.status = "empty";
      slot.error = "请先粘贴脚本或载入内置靶机";
      renderSlots();
      return;
    }
    slot.status = "validating";
    slot.error = "";
    slot.progress_detail = "";
    renderSlots();

    try {
      const resp = await fetch("/api/validate", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          raw_text: slot.raw_code,
          map_data: state.currentMap,
        }),
      });
      const data = await resp.json();
      if (data.ok) {
        slot.status = "ready";
        slot.cleaned_code = data.cleaned_code;
        slot.avg_ms = data.avg_ms || 0;
        slot.error = "";
        slot.status_badge = slot.manual_time_sec ? `[手动导入 · ${slot.manual_time_sec}s]` : "[手动导入]";
      } else {
        slot.status = data.error_type || "SYN";
        slot.cleaned_code = "";
        slot.error = data.error || "校验未通过";
      }
    } catch (err) {
      slot.status = "ERR";
      slot.error = `请求失败: ${err.message}`;
    }
    renderSlots();
  }

  function startCountdown(seconds, strictMode) {
    stopCountdown();
    const pill = document.getElementById("countdownPill");
    state.countdownEndMs = Date.now() + seconds * 1000;
    pill.classList.add("active");
    pill.classList.remove("urgent");

    const tick = () => {
      const remSec = Math.max(0, Math.ceil((state.countdownEndMs - Date.now()) / 1000));
      const mm = String(Math.floor(remSec / 60)).padStart(2, "0");
      const ss = String(remSec % 60).padStart(2, "0");
      pill.textContent = `${strictMode ? "严格倒计时" : "宽松计时"} ${mm}:${ss}`;
      pill.classList.toggle("urgent", remSec <= 30);
      if (remSec <= 0) {
        stopCountdown();
        if (strictMode && state.activeJobId) {
          cancelApiGeneration();
        }
      }
    };
    tick();
    state.countdownTimer = setInterval(tick, 500);
  }

  function stopCountdown() {
    if (state.countdownTimer) {
      clearInterval(state.countdownTimer);
      state.countdownTimer = null;
    }
    const pill = document.getElementById("countdownPill");
    pill.classList.remove("active", "urgent");
  }

  async function startApiGeneration(targetSlots = null) {
    if (!state.currentMap) {
      showToast("请先生成地图");
      return;
    }
    const apiSlots = (targetSlots || state.slots).filter((s) => s.source_mode === "api");
    if (!apiSlots.length) {
      showToast("当前没有设置为「API 自动」的槽位");
      return;
    }
    const timerMode = document.getElementById("cfgTimerMode").value;
    const timeLimitSec = Math.max(10, Number(document.getElementById("cfgTimeLimit").value) || 300);

    for (const s of apiSlots) {
      s.status = "generating";
      s.error = "";
      s.chars = 0;
      s.elapsed_sec = 0;
      s.progress_detail = "正在连接接口并下发 map.json...";
    }
    renderSlots();

    try {
      const resp = await fetch("/api/jobs/start", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          map_data: state.currentMap,
          slots: apiSlots.map((s) => ({
            slot_id: s.slot_id,
            display_name: s.display_name,
            source_mode: "api",
            cleaned_code: s.cleaned_code || "",
            api_config: s.api_config,
          })),
          timer_mode: timerMode,
          time_limit_sec: timeLimitSec,
          grace_sec: timerMode === "loose" ? 20 : 0,
        }),
      });
      if (!resp.ok) {
        const err = await resp.json();
        throw new Error(err.detail || "启动 API 任务失败");
      }
      const data = await resp.json();
      state.activeJobId = data.job_id;
      document.getElementById("btnCancelApi").style.display = "inline-block";
      updateLaunchSummary();
      startCountdown(timeLimitSec, timerMode === "strict");

      // 订阅 SSE 实时进度
      if (state.activeEventSource) {
        state.activeEventSource.close();
      }
      const es = new EventSource(`/api/jobs/${encodeURIComponent(data.job_id)}/stream`);
      state.activeEventSource = es;

      es.addEventListener("slot_progress", (ev) => {
        const p = JSON.parse(ev.data);
        const s = state.slots.find((item) => item.slot_id === p.slot_id);
        if (!s) return;
        s.status = p.status;
        s.chars = p.chars || s.chars;
        s.elapsed_sec = p.elapsed_sec || 0;
        s.progress_detail = p.detail || "";
        renderSlots();
      });

      es.addEventListener("slot_result", (ev) => {
        const r = JSON.parse(ev.data);
        const s = state.slots.find((item) => item.slot_id === r.slot_id);
        if (!s) return;
        s.status = r.status;
        s.error = r.error || "";
        s.progress_detail = "";
        s.status_badge = r.status_badge || `[${r.status}]`;
        s.avg_ms = r.avg_ms || 0;
        if (r.cleaned_code) {
          s.cleaned_code = r.cleaned_code;
          s.raw_code = r.cleaned_code;
        } else if (r.raw_text) {
          s.raw_code = r.raw_text;
        }
        renderSlots();
      });

      es.addEventListener("job_done", () => {
        es.close();
        state.activeEventSource = null;
        state.activeJobId = null;
        document.getElementById("btnCancelApi").style.display = "none";
        stopCountdown();
        updateLaunchSummary();
        showToast("所有 API 槽位已处理完毕，可立即启动对战！");
      });

      es.onerror = () => {
        if (state.activeEventSource === es) {
          es.close();
          state.activeEventSource = null;
          state.activeJobId = null;
          document.getElementById("btnCancelApi").style.display = "none";
          stopCountdown();
          updateLaunchSummary();
        }
      };
    } catch (err) {
      showToast(`调用 API 失败: ${err.message}`);
      for (const s of apiSlots) {
        s.status = "ERR";
        s.error = err.message;
      }
      renderSlots();
    }
  }

  async function cancelApiGeneration() {
    if (!state.activeJobId) return;
    try {
      await fetch(`/api/jobs/${encodeURIComponent(state.activeJobId)}/cancel`, { method: "POST" });
      showToast("已中止正在进行的 API 生成任务");
    } catch (_e) {}
  }

  async function generateNewMap() {
    const sizeVal = document.getElementById("cfgSize").value;
    const [cols, rows] = sizeVal.split("x").map(Number);
    const numTanks = Number(document.getElementById("cfgSlots").value);
    const zoneEnabled = document.getElementById("cfgZone").checked;

    initSlots(numTanks);
    const btn = document.getElementById("btnGenMap");
    btn.disabled = true;
    try {
      const resp = await fetch("/api/maps/new", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ cols, rows, num_tanks: numTanks, zone_enabled: zoneEnabled }),
      });
      if (!resp.ok) {
        const err = await resp.json();
        throw new Error(err.detail || "地图生成失败");
      }
      const data = await resp.json();
      state.currentMap = data.map;
      state.currentPrompt = data.prompt;
      document.getElementById("promptPreview").value = data.prompt;
      document.getElementById("mapMetaText").textContent =
        `${data.map.cols}×${data.map.rows} | 墙体 ${data.map.walls.length} 段 | Seed ${data.map.seed}`;
      window.TankArenaRenderer.drawMapPreview(
        document.getElementById("previewCanvas"),
        data.map,
        state.slots.map((s) => s.color)
      );
      showToast("已生成全新全连通安全迷宫");
    } catch (err) {
      showToast(`生成地图失败: ${err.message}`);
    } finally {
      btn.disabled = false;
    }
  }

  async function fillDemoAndValidate() {
    if (!state.builtinBots.length) {
      showToast("未找到内置靶机脚本");
      return;
    }
    for (let i = 0; i < state.slots.length; i++) {
      if (state.slots[i].source_mode !== "manual") continue;
      const bot = state.builtinBots[i % state.builtinBots.length];
      state.slots[i].raw_code = bot.code;
      state.slots[i].display_name = `${bot.name}_${i + 1}`;
      await validateSlot(i);
    }
    showToast("所有手动槽位已填入内置靶机并校验通过");
  }

  function startLiveMatch(payloadSlots) {
    if (state.liveWs) {
      try { state.liveWs.close(); } catch (_e) {}
      state.liveWs = null;
    }
    const proto = location.protocol === "https:" ? "wss" : "ws";
    const ws = new WebSocket(`${proto}://${location.host}/ws/live`);
    state.liveWs = ws;
    state.liveEvents = [];
    state.liveLastFrame = null;
    state.liveMouse.lmb = false;
    state.liveMouse.rmb = false;
    state.liveMouse.mmb = false;
    state.liveMouse.kb_move = 0;

    document.getElementById("btnLiveToReplay").style.display = "none";
    document.getElementById("liveEventList").innerHTML = "";
    document.getElementById("liveHeadline").textContent = "正在连接实时对战房间...";
    switchView("live");

    ws.onopen = () => {
      ws.send(JSON.stringify({
        type: "start",
        map_data: state.currentMap,
        slots: payloadSlots,
        timeout_policy: document.getElementById("cfgTimeoutPolicy").value,
        net_score_mode: document.getElementById("cfgNetScore").checked,
      }));
    };

    ws.onmessage = (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.type === "error") {
        showToast(`实时对战启动失败: ${msg.detail}`);
        document.getElementById("liveHeadline").textContent = `启动失败: ${msg.detail}`;
        return;
      }
      if (msg.type === "init") {
        state.liveMap = msg.map;
        state.liveMeta = msg.meta || {};
        state.liveHumanId = msg.human_id;
        document.getElementById("liveHeadline").textContent = "实时激战中！（鼠标在哪坦克往哪走，左键开火，右键原地刹车）";
        return;
      }
      if (msg.type === "frame") {
        state.liveLastFrame = msg.frame;
        if (msg.events && msg.events.length) {
          for (const e of msg.events) {
            state.liveEvents.push(e);
            appendLiveEvent(e);
          }
        }
        document.getElementById("liveTimerBadge").textContent = `剩余 ${Number(msg.time_remaining || 0).toFixed(1)}s`;
        const pBadge = document.getElementById("livePhaseBadge");
        if (msg.frame.phase === "shrinking") {
          pBadge.className = "pill SYN";
          pBadge.textContent = "激光缩圈中";
        } else {
          pBadge.className = "pill ready";
          pBadge.textContent = "正常交战";
        }
        renderLiveScoreboard(msg.frame);
        window.TankArenaRenderer.renderLiveFrame(
          document.getElementById("liveCanvas"),
          state.liveMap,
          msg.frame,
          state.liveMeta,
          state.liveEvents,
          state.liveHumanId,
          state.liveMouse
        );
        return;
      }
      if (msg.type === "finished" && msg.replay) {
        state.liveWs = null;
        document.getElementById("liveHeadline").textContent = msg.replay.result.headline || "对战结束";
        document.getElementById("btnLiveToReplay").style.display = "inline-block";
        loadReplay(msg.replay);
        refreshReplayHistory();
        showToast(`${msg.replay.result.headline} — 回放已自动保存！`);
      }
    };

    ws.onclose = () => {
      if (state.liveWs === ws) state.liveWs = null;
    };
  }

  function sendLiveMouseInput(force = false) {
    if (!state.liveWs || state.liveWs.readyState !== WebSocket.OPEN) return;
    const now = performance.now();
    if (!force && now - state.liveInputLastSend < 16) return;
    state.liveInputLastSend = now;
    state.liveWs.send(JSON.stringify({
      type: "input",
      mx: state.liveMouse.x,
      my: state.liveMouse.y,
      lmb: state.liveMouse.lmb,
      rmb: state.liveMouse.rmb,
      mmb: state.liveMouse.mmb,
      kb_move: state.liveMouse.kb_move,
    }));
  }

  function renderLiveScoreboard(frame) {
    const tbody = document.getElementById("liveScoreBody");
    tbody.innerHTML = "";
    for (const t of (frame.tanks || [])) {
      const m = state.liveMeta[t.id] || { display_name: t.id, color: "#38bdf8", status_badge: "" };
      const tr = document.createElement("tr");
      tr.innerHTML = `
        <td>
          <span class="slot-dot" style="display:inline-block;vertical-align:middle;background:${m.color};margin-right:5px;"></span>
          <strong>${escapeHtml(m.display_name)}</strong>
          <span class="badge-tag">${escapeHtml(m.status_badge || "")}</span>
        </td>
        <td style="color:${t.alive ? "#4ade80" : "#f87171"}">${t.alive ? "存活" : "阵亡"}</td>
        <td>${t.k}</td>
        <td>${t.s}</td>
      `;
      tbody.appendChild(tr);
    }
  }

  function appendLiveEvent(ev) {
    const list = document.getElementById("liveEventList");
    const div = document.createElement("div");
    div.className = "event-item";
    const nameOf = (id) => (id && state.liveMeta[id] ? state.liveMeta[id].display_name : id);
    let txt = ev.type;
    if (ev.type === "kill") txt = `${ev.posthumous ? "[尸体击杀] " : ""}${nameOf(ev.killer)} → ${nameOf(ev.victim)}`;
    else if (ev.type === "suicide") txt = `[自杀] ${nameOf(ev.victim)} 被自己反弹弹击中`;
    else if (ev.type === "zone_kill") txt = `[缩圈] ${nameOf(ev.victim)} 圈外淘汰`;
    div.innerHTML = `<span>${escapeHtml(txt)}</span><span style="color:#94a3b8;">${Number(ev.time || 0).toFixed(1)}s</span>`;
    list.prepend(div);
  }

  function bindLiveCanvasControls() {
    const canvas = document.getElementById("liveCanvas");
    const pad = 22;

    const updateMouseCoords = (e) => {
      const rect = canvas.getBoundingClientRect();
      if (!rect.width || !rect.height) return;
      const scaleX = canvas.width / rect.width;
      const scaleY = canvas.height / rect.height;
      state.liveMouse.x = (e.clientX - rect.left) * scaleX - pad;
      state.liveMouse.y = (e.clientY - rect.top) * scaleY - pad;
    };

    canvas.addEventListener("contextmenu", (e) => e.preventDefault());
    canvas.addEventListener("mousemove", (e) => {
      updateMouseCoords(e);
      sendLiveMouseInput(false);
    });
    canvas.addEventListener("mousedown", (e) => {
      e.preventDefault();
      updateMouseCoords(e);
      if (e.button === 0) state.liveMouse.lmb = true;
      else if (e.button === 2) state.liveMouse.rmb = true;
      else if (e.button === 1) state.liveMouse.mmb = true;
      sendLiveMouseInput(true);
    });
    window.addEventListener("mouseup", (e) => {
      let changed = false;
      if (e.button === 0 && state.liveMouse.lmb) { state.liveMouse.lmb = false; changed = true; }
      if (e.button === 2 && state.liveMouse.rmb) { state.liveMouse.rmb = false; changed = true; }
      if (e.button === 1 && state.liveMouse.mmb) { state.liveMouse.mmb = false; changed = true; }
      if (changed) sendLiveMouseInput(true);
    });
    window.addEventListener("keydown", (e) => {
      if (!state.liveWs) return;
      if (e.key === "w" || e.key === "W" || e.key === "ArrowUp") {
        state.liveMouse.kb_move = 1;
        sendLiveMouseInput(true);
      } else if (e.key === "s" || e.key === "S" || e.key === "ArrowDown") {
        state.liveMouse.kb_move = -1;
        sendLiveMouseInput(true);
      }
    });
    window.addEventListener("keyup", (e) => {
      if (!state.liveWs) return;
      if (["w", "W", "ArrowUp", "s", "S", "ArrowDown"].includes(e.key)) {
        state.liveMouse.kb_move = 0;
        sendLiveMouseInput(true);
      }
    });
    document.getElementById("btnAbortLive").addEventListener("click", () => {
      if (state.liveWs && state.liveWs.readyState === WebSocket.OPEN) {
        state.liveWs.send(JSON.stringify({ type: "abort" }));
      }
      switchView("lobby");
    });
    document.getElementById("btnLiveToReplay").addEventListener("click", () => {
      switchView("replay");
      state.playing = true;
      updatePlayBtn();
    });
  }

  async function startMatch() {
    if (!state.currentMap) {
      showToast("请先生成地图");
      return;
    }

    const payloadSlots = state.slots.map((s) => ({
      slot_id: s.slot_id,
      display_name: s.display_name || s.slot_id,
      source_mode: s.source_mode,
      status: s.source_mode === "human" ? "ready" : (s.status === "ready" ? "ready" : (s.status === "empty" ? "TLE" : s.status)),
      status_badge: s.status_badge,
      color: s.color,
      script_code: s.source_mode === "human" ? "" : (s.status === "ready" ? (s.cleaned_code || s.raw_code) : ""),
    }));

    // 只要存在玩家鼠标槽位，直接进入 60Hz WebSocket 实时人机对战！
    if (payloadSlots.some((s) => s.source_mode === "human")) {
      startLiveMatch(payloadSlots);
      return;
    }

    const btn = document.getElementById("btnStartMatch");
    btn.disabled = true;
    btn.textContent = "模拟对战计算中...";

    try {
      const resp = await fetch("/api/matches/run", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          map_data: state.currentMap,
          slots: payloadSlots,
          timeout_policy: document.getElementById("cfgTimeoutPolicy").value,
          net_score_mode: document.getElementById("cfgNetScore").checked,
        }),
      });
      if (!resp.ok) {
        const err = await resp.json();
        throw new Error(err.detail || "运行失败");
      }
      const replay = await resp.json();
      loadReplay(replay);
      refreshReplayHistory();
      switchView("replay");
      state.playing = true;
      updatePlayBtn();
      showToast(`模拟完成（耗时 ${replay.result.sim_wall_ms || 0}ms），开始播放回放！`);
    } catch (err) {
      showToast(`对战失败: ${err.message}`);
    } finally {
      btn.disabled = false;
      btn.textContent = "启动 150s 对战并看回放";
    }
  }

  function loadReplay(replay) {
    state.replay = replay;
    state.frameFloat = 0;
    state.playing = false;

    const maxIdx = Math.max(0, (replay.frames || []).length - 1);
    const seek = document.getElementById("seekBar");
    seek.max = String(maxIdx);
    seek.value = "0";

    const res = replay.result || {};
    document.getElementById("replayHeadline").textContent = res.headline || replay.match_id;
    document.getElementById("replayFinishReason").textContent = res.finish_reason || "";

    const tbody = document.getElementById("rankingBody");
    tbody.innerHTML = "";
    for (const r of (replay.rankings || [])) {
      const tr = document.createElement("tr");
      const badgeCls = r.dnf ? "badge-tag dnf" : "badge-tag";
      tr.innerHTML = `
        <td>${r.rank ?? "DNF"}</td>
        <td>
          <span class="slot-dot" style="display:inline-block;vertical-align:middle;background:${r.color};margin-right:5px;"></span>
          <strong>${escapeHtml(r.display_name)}</strong>
          <span class="${badgeCls}">${escapeHtml(r.status_badge || "")}</span>
        </td>
        <td>${r.kills}</td>
        <td>${r.suicides}</td>
        <td>${r.dnf ? "—" : (r.alive ? `${r.survival_time}s 存活` : `${r.survival_time}s`)}</td>
      `;
      tbody.appendChild(tr);
    }

    const evList = document.getElementById("eventList");
    evList.innerHTML = "";
    const metaById = {};
    (replay.rankings || []).forEach((r) => { metaById[r.id] = r.display_name; });

    const events = replay.events || [];
    if (!events.length) {
      evList.innerHTML = `<div style="font-size:12px;color:#64748b;">本局无击杀事件</div>`;
    } else {
      for (const ev of events) {
        const div = document.createElement("div");
        div.className = "event-item";
        let text = ev.detail || ev.type;
        if (ev.type === "kill") {
          text = `${ev.posthumous ? "[尸体击杀] " : ""}${metaById[ev.killer] || ev.killer} → ${metaById[ev.victim] || ev.victim}`;
        } else if (ev.type === "suicide") {
          text = `[自杀] ${metaById[ev.victim] || ev.victim} 被自己反弹弹击中`;
        } else if (ev.type === "zone_kill") {
          text = `[缩圈] ${metaById[ev.victim] || ev.victim} 圈外淘汰`;
        }
        div.innerHTML = `<span>${escapeHtml(text)}</span><span style="color:#94a3b8;">${(ev.time || 0).toFixed(1)}s</span>`;
        div.addEventListener("click", () => {
          const targetTick = Math.max(0, (ev.tick || 0) - 30);
          let bestIdx = 0;
          for (let i = 0; i < replay.frames.length; i++) {
            if (replay.frames[i].tick >= targetTick) { bestIdx = i; break; }
          }
          state.frameFloat = bestIdx;
          renderCurrentFrame();
        });
        evList.appendChild(div);
      }
    }

    updatePlayBtn();
    renderCurrentFrame();
  }

  function renderCurrentFrame() {
    if (!state.replay || !state.replay.frames || !state.replay.frames.length) return;
    const idx = Math.max(0, Math.min(Math.floor(state.frameFloat), state.replay.frames.length - 1));
    const frame = state.replay.frames[idx];
    const totalDur = state.replay.result ? state.replay.result.duration_sec : 0;

    document.getElementById("seekBar").value = String(idx);
    document.getElementById("timeDisplay").textContent =
      `${(frame.t || 0).toFixed(1)}s / ${Number(totalDur || 0).toFixed(1)}s`;

    const badge = document.getElementById("replayPhaseBadge");
    if (frame.phase === "shrinking") {
      badge.className = "pill SYN";
      badge.textContent = "激光缩圈中";
    } else {
      badge.className = "pill ready";
      badge.textContent = "正常交战";
    }

    window.TankArenaRenderer.renderReplayFrame(
      document.getElementById("replayCanvas"),
      state.replay,
      idx
    );
  }

  function updatePlayBtn() {
    document.getElementById("btnPlayPause").textContent = state.playing ? "暂停" : "播放";
  }

  function rafLoop(ts) {
    if (state.lastRafTs === 0) state.lastRafTs = ts;
    const dtSec = Math.min(0.1, (ts - state.lastRafTs) / 1000);
    state.lastRafTs = ts;

    if (state.playing && state.replay && state.replay.frames && state.replay.frames.length > 1) {
      const tickRate = (state.replay.map && state.replay.map.rules && state.replay.map.rules.tick_rate) || 60;
      const stride = (state.replay.config && state.replay.config.replay_sample_stride) || 2;
      const fps = tickRate / stride;
      state.frameFloat += dtSec * fps * state.speed;
      if (state.frameFloat >= state.replay.frames.length - 1) {
        state.frameFloat = state.replay.frames.length - 1;
        state.playing = false;
        updatePlayBtn();
      }
      renderCurrentFrame();
    }
    requestAnimationFrame(rafLoop);
  }

  async function refreshReplayHistory() {
    try {
      const resp = await fetch("/api/replays");
      const data = await resp.json();
      const list = document.getElementById("historyList");
      list.innerHTML = "";
      if (!data.replays || !data.replays.length) {
        list.innerHTML = `<div style="font-size:12px;color:#64748b;">暂无历史战报</div>`;
        return;
      }
      for (const item of data.replays) {
        const div = document.createElement("div");
        div.className = "history-item";
        div.innerHTML = `
          <span><strong>${escapeHtml(item.headline)}</strong> (${item.player_count}人)</span>
          <span style="color:#94a3b8;">${Number(item.duration_sec || 0).toFixed(1)}s</span>
        `;
        div.addEventListener("click", async () => {
          const r = await fetch(`/api/replays/${encodeURIComponent(item.match_id)}`);
          if (r.ok) {
            loadReplay(await r.json());
            showToast(`已载入战报: ${item.match_id}`);
          }
        });
        list.appendChild(div);
      }
    } catch (_e) {}
  }

  function escapeHtml(s) {
    return String(s ?? "")
      .replaceAll("&", "&amp;")
      .replaceAll("<", "&lt;")
      .replaceAll(">", "&gt;")
      .replaceAll('"', "&quot;");
  }

  async function boot() {
    try {
      const [bResp, pResp] = await Promise.all([
        fetch("/api/bots/builtin"),
        fetch("/api/presets"),
      ]);
      state.builtinBots = (await bResp.json()).bots || [];
      state.apiPresets = (await pResp.json()).presets || [];
    } catch (_e) {}

    document.getElementById("btnGenMap").addEventListener("click", generateNewMap);
    document.getElementById("cfgSlots").addEventListener("change", generateNewMap);
    document.getElementById("btnFillDemo").addEventListener("click", fillDemoAndValidate);
    document.getElementById("btnDispatchApi").addEventListener("click", () => startApiGeneration(null));
    document.getElementById("btnCancelApi").addEventListener("click", cancelApiGeneration);
    document.getElementById("btnStartMatch").addEventListener("click", startMatch);
    document.getElementById("btnRefreshReplays").addEventListener("click", refreshReplayHistory);

    const copyPrompt = () => {
      if (!state.currentPrompt) return;
      navigator.clipboard.writeText(state.currentPrompt);
      showToast("已复制完整参赛 Prompt");
    };
    document.getElementById("btnCopyPrompt").addEventListener("click", copyPrompt);
    document.getElementById("btnCopyPrompt2").addEventListener("click", copyPrompt);

    document.getElementById("btnPlayPause").addEventListener("click", () => {
      if (!state.replay) return;
      if (state.frameFloat >= state.replay.frames.length - 1) state.frameFloat = 0;
      state.playing = !state.playing;
      updatePlayBtn();
    });
    document.getElementById("btnRestart").addEventListener("click", () => {
      if (!state.replay) return;
      state.frameFloat = 0;
      state.playing = true;
      updatePlayBtn();
      renderCurrentFrame();
    });
    document.getElementById("selSpeed").addEventListener("change", (e) => {
      state.speed = Number(e.target.value) || 1;
    });
    document.getElementById("seekBar").addEventListener("input", (e) => {
      state.frameFloat = Number(e.target.value) || 0;
      renderCurrentFrame();
    });

    bindLiveCanvasControls();
    await generateNewMap();
    await refreshReplayHistory();
    requestAnimationFrame(rafLoop);
  }

  boot();
})();
