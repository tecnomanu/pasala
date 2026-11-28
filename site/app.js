(() => {
  "use strict";

  /* ---------- Language ---------- */
  const EN = {
    "nav.platforms": "Platforms",
    "nav.downloads": "Downloads",
    "island.connected": "2 devices connected",
    "island.arriving": "Arriving from Android",
    "island.arrived": "Arrived from Android",
    "island.of": "of",
    "island.done": "3 photos arrived",
    "island.devices": "Your devices",
    "island.online": "Online",
    "island.drop": "Drop it on a device",
    "island.sending": "Sending to {n}",
    "island.sent": "Done, {n} has it now",
    "phone.photos": "Photos",
    "phone.got": "From your Mac",
    "phone.empty": "What you send shows up here.",
    "try.title": "Send a file from the island",
    "try.lead": "Drag a file up to the island and drop it on the Android. You can also tap it.",
    "file.pdf": "notes.pdf",
    "file.jpg": "beach.jpg",
    "file.txt": "list.txt",
    "file.mp4": "video.mp4",
    "bytes.of": "{a} of {b}",
    "hero.title": "Phone to computer.<br>Computer to phone.",
    "hero.lead": "Pasala sends files and text between your Mac, iPhone, Android, Windows and Linux, over your home Wi-Fi or Tailscale. No cloud, no accounts, no telemetry.",
    "cta.download": "Download Pasala",
    "cta.all": "All platforms",
    "hero.oss": "Open source, MIT license.",
    "phone.share": "Pass with Pasala",
    "demo.title": "What it really looks like",
    "demo.lead": "The Android passes three photos to the Mac and they drop into the island. Then a file dragged from Finder goes back to the Android and opens there.",
    "pl.title": "One app on everything you use",
    "pl.mac.1": "An island at the top center, like a notch. When files arrive it unfolds and the thumbnails drop in with their progress.",
    "pl.mac.2": "Drag files to the island and drop them on a device to send them. In Finder, right-click › Send with Pasala.",
    "pl.android.1": "It shows up in Share for any file: pick where it goes and you're done.",
    "pl.android.2": "It receives in the background, and photos and videos that arrive show up in your gallery.",
    "pl.ios.1": "Also in Share, or pick photos, videos and files from the app.",
    "pl.ios.2": "It receives while Pasala is open. What arrives stays in Files and, if you want, in Photos.",
    "pl.desk.name": "Windows and Linux",
    "pl.desk.1": "The same island at the top center, and a menu in the system tray.",
    "pl.desk.2": "<kbd>Ctrl</kbd>+<kbd>Alt</kbd>+<kbd>P</kbd> sends the text you copied, from any app. Right-click files › Send to › Pasala.",
    "ex.text.t": "Text, not just files",
    "ex.text.d": "Select some text and pass it. On the other side it's ready to copy, without overwriting your clipboard.",
    "ex.col.t": "Collections",
    "ex.col.d": "Named folders your other devices can pick when they send you something.",
    "ex.mcp.t": "For AI agents",
    "ex.mcp.d": "With the MCP server, Claude or another agent sees what arrived, looks at an image and sends files to your devices.",
    "how.title": "How it works",
    "how.1.t": "Install it on two devices",
    "how.1.d": "Computer, phone, tablet: any combination.",
    "how.2.t": "Pair them once",
    "how.2.d": "One shows a QR code and the other scans it. The code works once and expires in five minutes.",
    "how.3.t": "Pass whatever you want",
    "how.3.d": "Any device sends to any other, over your home network or over Tailscale from anywhere. Files go straight from one device to the other.",
    "dl.title": "Download Pasala",
    "dl.lead": "Free, no sign-up. Install it on at least two devices to start passing things.",
    "dl.here": "Your system",
    "dl.mac.req": "Apple Silicon and Intel, macOS 14 or later.",
    "dl.mac.btn": "Download .zip",
    "dl.mac.note": "It isn't notarized by Apple yet: the first time, right-click it › Open, or go to System Settings › Privacy & Security › Open Anyway.",
    "dl.win.req": "Windows 10 and 11. Comes with everything it needs.",
    "dl.win.btn": "Download .msi",
    "dl.win.note": "If Windows says the installer isn't recognized, click More info › Run anyway.",
    "dl.lin.req": "Ubuntu and Debian with the .deb; any x64 Linux with the AppImage.",
    "dl.and.req": "Android 10 or later.",
    "dl.and.btn": "Download .apk",
    "dl.and.note": "When you open it, Android asks for permission to install apps from your browser or files app.",
    "dl.ios.req": "iOS 17 or later.",
    "dl.ios.btn": "How to install it",
    "dl.ios.note": "No download yet: it's installed from a Mac with Xcode.",
    "dl.releases": "All versions",
    "dl.code": "Code on GitHub",
    "ag.title": "Using an AI agent?",
    "ag.body": "Ask Claude, Codex or Cursor to read <a href=\"https://github.com/tecnomanu/pasala/blob/main/AGENT_INSTALL.md\">AGENT_INSTALL.md</a>. It has everything to install Pasala on your computer and phones, pair them and connect.",
    "foot": "Pasala is open source, MIT licensed.",
  };
  const ES = { "island.arrived": "Llegó de Android", "island.done": "Llegaron 3 fotos", "island.sending": "Mandando a {n}", "island.sent": "Listo, ya lo tiene {n}", "bytes.of": "{a} de {b}" };
  document.querySelectorAll("[data-i18n]").forEach(el => { ES[el.dataset.i18n] = el.innerHTML; });

  const store = {
    get() { try { return localStorage.getItem("pasala-lang"); } catch { return null; } },
    set(v) { try { localStorage.setItem("pasala-lang", v); } catch { /* private mode */ } },
  };
  let lang = store.get() || ((navigator.language || "es").toLowerCase().startsWith("es") ? "es" : "en");
  let onLang = () => {};
  const t = key => (lang === "en" ? EN : ES)[key] ?? ES[key] ?? key;

  function applyLang() {
    document.documentElement.lang = lang;
    document.querySelectorAll("[data-i18n]").forEach(el => { el.innerHTML = t(el.dataset.i18n); });
    onLang();
    document.title = lang === "en" ? "Pasala: pass files between your devices" : "Pasala: pasá archivos entre tus dispositivos";
    setHeroCta();
  }
  document.querySelector(".lang").addEventListener("click", () => {
    lang = lang === "es" ? "en" : "es";
    store.set(lang);
    applyLang();
  });

  /* ---------- The visitor's system ---------- */
  function detectOS() {
    const ua = navigator.userAgent || "";
    const plat = (navigator.userAgentData && navigator.userAgentData.platform) || navigator.platform || "";
    if (/android/i.test(ua)) return "android";
    if (/iphone|ipad|ipod/i.test(ua) || (/mac/i.test(plat) && navigator.maxTouchPoints > 1)) return "ios";
    if (/mac/i.test(plat) || /mac os x/i.test(ua)) return "mac";
    if (/win/i.test(plat) || /windows/i.test(ua)) return "windows";
    if (/linux|x11|cros/i.test(plat + ua)) return "linux";
    return null;
  }
  const os = detectOS();
  const card = os && document.querySelector(`.dl[data-os="${os}"]`);
  if (card) {
    card.classList.add("is-yours");
    card.parentElement.prepend(card);
  }
  function setHeroCta() {
    const a = document.getElementById("hero-download");
    const span = a.querySelector("span");
    const labels = {
      mac: ["Descargar para Mac", "Download for Mac"],
      windows: ["Descargar para Windows", "Download for Windows"],
      linux: ["Descargar para Linux", "Download for Linux"],
      android: ["Descargar para Android", "Download for Android"],
      ios: ["Cómo instalarla en iPhone", "Install it on iPhone"],
    };
    if (!card || !labels[os]) return;
    span.textContent = labels[os][lang === "en" ? 1 : 0];
    a.href = os === "linux" ? "#descargas" : card.querySelector("a.btn").href;
  }
  applyLang();

  /* ---------- Reveal the platform rows once ---------- */
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (!reduce && "IntersectionObserver" in window) {
    const els = document.querySelectorAll(".pl, .extra, .steps li");
    els.forEach(el => el.classList.add("reveal"));
    const io = new IntersectionObserver(entries => {
      entries.forEach(e => {
        if (!e.isIntersecting) return;
        const siblings = [...e.target.parentElement.children];
        e.target.style.transitionDelay = `${Math.min(siblings.indexOf(e.target), 4) * 70}ms`;
        e.target.classList.add("in");
        io.unobserve(e.target);
      });
    }, { rootMargin: "0px 0px -10% 0px" });
    els.forEach(el => io.observe(el));
  }

  /* ---------- The island: fixed at the top, driven by the hero loop or by the visitor ---------- */
  const NS = "http://www.w3.org/2000/svg";
  const $ = id => document.getElementById(id);
  const sleep = ms => new Promise(r => setTimeout(r, ms));
  const fmt = (key, n) => t(key).replace("{n}", n);

  const island = $("island");
  const trails = $("trails");
  const idleText = island.querySelector(".island-text");
  const idleThumb = island.querySelector(".island-thumb");
  const measure = idleText.cloneNode();
  measure.classList.add("measure");
  island.querySelector(".iv-idle").appendChild(measure);

  let idle = { key: "island.connected", thumb: null, n: "" };
  let sendHeadState = null; // { key, n } while the send view shows

  function setView(v) {
    island.dataset.view = v;
    island.classList.toggle("is-open", v !== "idle");
  }
  // The closed pill: as wide as what it says.
  function setIdle(key, thumb = null, n = "") {
    idle = { key, thumb, n };
    const text = fmt(key, n);
    idleText.textContent = text;
    measure.textContent = text;
    idleThumb.className = "island-thumb" + (thumb ? " " + thumb : "");
    island.classList.toggle("has-thumb", !!thumb);
    const small = innerWidth <= 560;
    const gap = small ? 7 : 9, pad = small ? 28 : 36, plane = small ? 13 : 15, th = small ? 17 : 20;
    const parts = thumb ? 4 : 3;
    const w = measure.offsetWidth + plane + 7 + (thumb ? th : 0) + gap * (parts - 1) + pad + 10;
    island.style.setProperty("--pill-w", Math.max(small ? 170 : 210, Math.ceil(w)) + "px");
  }
  onLang = () => {
    setIdle(idle.key, idle.thumb, idle.n);
    if (sendHeadState) $("send-head").textContent = fmt(sendHeadState.key, sendHeadState.n);
  };
  setView("idle");
  setIdle("island.connected");

  function center(el) {
    const r = el.getBoundingClientRect();
    return { x: r.left + r.width / 2, y: r.top + r.height / 2, w: r.width, h: r.height };
  }
  function clearFx() {
    trails.replaceChildren();
    document.querySelectorAll(".flyer").forEach(f => f.remove());
  }

  // A card flies along a dotted paper-plane trail, in window coordinates.
  async function flyBetween({ from, to, cls = "", inner = "", start, end, bend = 120, duration = 950 }) {
    const path = document.createElementNS(NS, "path");
    const cx = (from.x + to.x) / 2 + bend;
    const cy = Math.min(from.y, to.y) + Math.abs(from.y - to.y) * 0.15;
    path.setAttribute("d", `M${from.x},${from.y} Q${cx},${cy} ${to.x},${to.y}`);
    trails.appendChild(path);
    const len = path.getTotalLength();
    path.animate([{ opacity: 0 }, { opacity: .9 }], { duration: 200, fill: "forwards" });
    const dash = path.animate([{ strokeDashoffset: 0 }, { strokeDashoffset: -66 }], { duration: 900, iterations: Infinity });

    const f = document.createElement("div");
    f.className = "flyer " + cls;
    f.innerHTML = inner;
    f.style.cssText = `left:${from.x - start.w / 2}px;top:${from.y - start.h / 2}px;width:${start.w}px;height:${start.h}px`;
    document.body.appendChild(f);
    const frames = [];
    const N = 24, sx = end.w / start.w, sy = end.h / start.h, dir = Math.sign(bend) || 1;
    for (let k = 0; k <= N; k++) {
      const p = k / N;
      const pt = path.getPointAtLength(len * p);
      const rot = Math.sin(p * Math.PI) * 12 * dir;
      frames.push({ transform: `translate(${pt.x - from.x}px, ${pt.y - from.y}px) scale(${1 + (sx - 1) * p}, ${1 + (sy - 1) * p}) rotate(${rot}deg)` });
    }
    await f.animate(frames, { duration, easing: "cubic-bezier(.45,.05,.3,1)", fill: "forwards" }).finished.catch(() => {});
    f.remove();
    path.animate([{ opacity: .9 }, { opacity: 0 }], { duration: 450, fill: "forwards" }).finished
      .then(() => { dash.cancel(); path.remove(); }).catch(() => {});
  }

  function fillRing(slot, ms, ok, onProgress) {
    const ring = slot.querySelector(".ring-fill");
    const t0 = performance.now();
    return new Promise(resolve => {
      const step = now => {
        if (!ok()) return resolve(false);
        const p = Math.min(1, (now - t0) / ms);
        ring.style.strokeDashoffset = 94.25 * (1 - p);
        onProgress && onProgress(p);
        if (p < 1) requestAnimationFrame(step); else resolve(true);
      };
      requestAnimationFrame(step);
    });
  }

  /* ---------- Hero loop: devices, then three photos from the phone ---------- */
  const hero = $("hero");
  const sheet = $("sheet");
  const target = $("target-mac");
  const photos = [...document.querySelectorAll(".gallery [data-n]")];
  const slots = [...island.querySelectorAll(".iv-recv .slot")];
  const kinds = ["p-sunset", "p-sea", "p-night"];
  const bar = $("bar");
  const count = $("count");
  const recvHead = $("recv-head");

  let owner = null;      // "hero" | "user" | null
  let runId = 0;
  let phase = "intro";
  let heroVisible = false;

  function resetHeroPhone() {
    sheet.classList.remove("up");
    target.classList.remove("tap");
    photos.forEach(p => p.classList.remove("picked", "gone"));
  }
  function resetRecv() {
    slots.forEach(s => {
      s.className = "slot";
      s.querySelector(".photo")?.remove();
      s.querySelector(".ring-fill").style.strokeDashoffset = 94.25;
    });
    bar.style.width = "0";
    bar.parentElement.classList.remove("done");
    count.textContent = "0";
    recvHead.dataset.i18n = "island.arriving";
    recvHead.innerHTML = t("island.arriving");
  }

  async function flyPhoto(i, ok) {
    const from = center(photos[i]);
    const to = center(slots[i]);
    photos[i].classList.add("gone");
    await flyBetween({ from, to, cls: kinds[i], start: { w: from.w, h: from.h }, end: { w: to.w, h: to.h }, bend: 120 + (i - 1) * 90 });
    if (!ok()) return;
    const ph = document.createElement("div");
    ph.className = "photo " + kinds[i];
    slots[i].prepend(ph);
    slots[i].classList.add("has-photo");
    slots[i].animate([{ transform: "scale(.8)" }, { transform: "scale(1.08)" }, { transform: "scale(1)" }], { duration: 420, easing: "cubic-bezier(.34,1.56,.64,1)" });
  }

  async function heroLoop() {
    const id = ++runId;
    owner = "hero";
    const ok = () => id === runId;
    while (ok()) {
      phase = "intro";
      clearFx(); resetHeroPhone(); resetRecv();
      setView("idle"); setIdle("island.connected");
      await sleep(1300); if (!ok()) return;
      // Like hovering the island: your devices, online.
      setView("devices");
      await sleep(2200); if (!ok()) return;
      setView("idle");
      await sleep(700); if (!ok()) return;

      phase = "recv";
      for (let i = 0; i < 3; i++) { photos[i].classList.add("picked"); await sleep(240); if (!ok()) return; }
      await sleep(250);
      sheet.classList.add("up");
      await sleep(750); if (!ok()) return;
      target.classList.add("tap");
      await sleep(360); if (!ok()) return;
      sheet.classList.remove("up");
      photos.forEach(p => p.classList.remove("picked"));
      setView("recv");
      await sleep(650); if (!ok()) return;

      const progress = [0, 0, 0];
      const rings = [];
      for (let i = 0; i < 3; i++) {
        await flyPhoto(i, ok); if (!ok()) return;
        rings.push(fillRing(slots[i], 900 + i * 350, ok, p => {
          progress[i] = p;
          bar.style.width = (progress.reduce((a, b) => a + b, 0) / 3 * 100) + "%";
          if (p >= 1) { slots[i].classList.add("done"); count.textContent = String(slots.filter(s => s.classList.contains("done")).length); }
        }));
        await sleep(180);
      }
      await Promise.all(rings); if (!ok()) return;
      bar.parentElement.classList.add("done");
      recvHead.dataset.i18n = "island.arrived";
      recvHead.innerHTML = t("island.arrived");
      await sleep(2000); if (!ok()) return;

      setView("idle");
      setIdle("island.done", "p-sunset");
      photos.forEach(p => p.classList.remove("gone"));
      phase = "done";
      await sleep(3400);
    }
  }

  // Out of view: stop and leave the pill showing how that step ends.
  function stopHero() {
    if (owner !== "hero") return;
    runId++;
    owner = null;
    clearFx(); resetHeroPhone(); resetRecv();
    setView("idle");
    if (phase === "recv" || phase === "done") setIdle("island.done", "p-sunset");
    else setIdle("island.connected");
  }

  if (!reduce) {
    new IntersectionObserver(([e]) => {
      heroVisible = e.isIntersecting && e.intersectionRatio >= 0.2;
      if (heroVisible && owner === null && !document.hidden) heroLoop();
      else if (!heroVisible) stopHero();
    }, { threshold: [0, 0.2, 0.5] }).observe(hero);
    document.addEventListener("visibilitychange", () => {
      if (document.hidden) stopHero();
      else if (heroVisible && owner === null) heroLoop();
    });
  }

  /* ---------- Try it: drag a file from the laptop to the island ---------- */
  const files = [...document.querySelectorAll(".dfile")];
  const dropTiles = [...island.querySelectorAll(".drop-tile")];
  const miniPhone = $("mini-phone");
  const toast = $("mini-toast");
  const list = $("mini-list");
  const sendHead = $("send-head");
  const sendSlot = $("send-slot");
  const sendIcon = $("send-icon");
  const sendName = $("send-name");
  const sendBytes = $("send-bytes");
  const sendBar = $("send-bar");
  let busy = false;

  const size = v => v >= 1
    ? (lang === "es" ? v.toFixed(1).replace(".", ",") : v.toFixed(1)) + " MB"
    : Math.max(1, Math.round(v * 1000)) + " KB";
  const bytes = (a, b) => t("bytes.of").replace("{a}", size(a)).replace("{b}", size(b));

  function takeIsland() {
    if (owner === "hero") { runId++; clearFx(); resetHeroPhone(); resetRecv(); }
    owner = "user";
  }
  function releaseIsland() {
    owner = null;
    setTimeout(() => {
      if (owner === null && heroVisible && !reduce && !document.hidden) heroLoop();
    }, 2600);
  }

  function makeGhost(btn) {
    const c = center(btn.querySelector(".dfile-icon"));
    const g = document.createElement("div");
    g.className = "ghost";
    g.innerHTML = `<span class="dfile-icon k-${btn.dataset.kind}"></span>`;
    document.body.appendChild(g);
    placeGhost(g, c.x, c.y);
    return g;
  }
  function placeGhost(g, x, y) { g.style.left = (x - 32) + "px"; g.style.top = (y - 38) + "px"; }

  function nearIsland(x, y) {
    const r = island.getBoundingClientRect();
    const cx = r.left + r.width / 2;
    return y < Math.max(r.bottom, 40) + 150 && Math.abs(x - cx) < Math.max(r.width / 2 + 140, 280);
  }
  function hotTile(x, y) {
    let hit = null;
    dropTiles.forEach(tl => {
      const r = tl.getBoundingClientRect();
      const inside = x >= r.left - 8 && x <= r.right + 8 && y >= r.top - 8 && y <= r.bottom + 8;
      tl.classList.toggle("hot", inside);
      if (inside) hit = tl;
    });
    return hit;
  }
  function clearHot() { dropTiles.forEach(tl => tl.classList.remove("hot")); }

  // The file lands in the island, then goes to the device.
  async function send(btn, g, tile) {
    busy = true;
    const name = tile.dataset.name;
    const kind = btn.dataset.kind;
    const total = Number(btn.dataset.size);
    clearHot();
    sendHeadState = { key: "island.sending", n: name };
    sendHead.textContent = fmt("island.sending", name);
    sendIcon.className = "dfile-icon k-" + kind;
    sendName.textContent = btn.querySelector(".dfile-name").textContent;
    sendBytes.textContent = bytes(0, total);
    sendBar.style.width = "0";
    sendBar.parentElement.classList.remove("done");
    sendSlot.className = "slot";
    sendSlot.querySelector(".ring-fill").style.strokeDashoffset = 94.25;
    setView("send");
    await sleep(340);

    const to = center(sendSlot);
    const gc = center(g);
    await g.animate([{ transform: "none", opacity: 1 }, { transform: `translate(${to.x - gc.x}px, ${to.y - gc.y}px) scale(.75)`, opacity: .2 }],
      { duration: 380, easing: "cubic-bezier(.3,.7,.3,1)", fill: "forwards" }).finished.catch(() => {});
    g.remove();
    sendSlot.classList.add("has-photo");
    await sleep(200);

    const from = center(sendSlot);
    let dest;
    if (name === "Android") {
      const r = miniPhone.getBoundingClientRect();
      dest = { x: r.left + r.width / 2, y: r.top + r.height * 0.3 };
    } else {
      dest = { x: innerWidth + 60, y: from.y + 120 };
    }
    const flight = flyBetween({
      from, to: dest, cls: "doc", inner: `<span class="dfile-icon k-${kind}"></span>`,
      start: { w: 40, h: 49 }, end: { w: 30, h: 37 }, bend: -90, duration: 1300,
    });
    await fillRing(sendSlot, 1300, () => true, p => {
      sendBar.style.width = (p * 100) + "%";
      sendBytes.textContent = bytes(p * total, total);
    });
    await flight;

    sendSlot.classList.add("done");
    sendBar.parentElement.classList.add("done");
    sendHeadState = { key: "island.sent", n: name };
    sendHead.textContent = fmt("island.sent", name);
    if (name === "Android") {
      const fname = btn.querySelector(".dfile-name").textContent;
      $("toast-icon").className = "dfile-icon k-" + kind;
      $("toast-name").textContent = fname;
      toast.classList.add("show");
      setTimeout(() => toast.classList.remove("show"), 2200);
      const li = document.createElement("li");
      li.innerHTML = `<span class="dfile-icon k-${kind}"></span><span></span>`;
      li.lastChild.textContent = fname;
      list.prepend(li);
      while (list.children.length > 4) list.lastChild.remove();
    }
    await sleep(1800);

    sendHeadState = null;
    setView("idle");
    setIdle("island.sent", "k-" + kind, name);
    btn.classList.remove("lifted");
    busy = false;
    releaseIsland();
  }

  // Tap, click or keyboard: play the same drag by itself.
  async function autoSend(btn) {
    if (busy) return;
    busy = true;
    takeIsland();
    btn.classList.add("lifted");
    const g = makeGhost(btn);
    setView("drop");
    await sleep(420);
    const tile = $("drop-android");
    const from = center(g), to = center(tile);
    await g.animate([{ transform: "none" }, { transform: `translate(${(to.x - from.x) * .55 + 60}px, ${(to.y - from.y) * .5}px) rotate(-8deg)` },
      { transform: `translate(${to.x - from.x}px, ${to.y - from.y}px) rotate(0deg)` }],
      { duration: 900, easing: "cubic-bezier(.45,.05,.3,1)", fill: "forwards" }).finished.catch(() => {});
    g.getAnimations().forEach(a => a.cancel());
    placeGhost(g, to.x, to.y);
    tile.classList.add("hot");
    await sleep(280);
    await send(btn, g, tile);
  }

  files.forEach(btn => {
    btn.addEventListener("pointerdown", e => {
      if (busy || e.button > 0) return;
      e.preventDefault();
      btn.setPointerCapture(e.pointerId);
      const sx = e.clientX, sy = e.clientY;
      let g = null;
      const move = ev => {
        if (!g && Math.hypot(ev.clientX - sx, ev.clientY - sy) > 6) {
          takeIsland();
          setView("idle");
          g = makeGhost(btn);
          btn.classList.add("lifted");
        }
        if (!g) return;
        placeGhost(g, ev.clientX, ev.clientY);
        const near = nearIsland(ev.clientX, ev.clientY);
        if (near && island.dataset.view !== "drop") setView("drop");
        if (!near && island.dataset.view === "drop") { setView("idle"); clearHot(); }
        if (near) hotTile(ev.clientX, ev.clientY);
      };
      const up = ev => {
        btn.removeEventListener("pointermove", move);
        btn.removeEventListener("pointerup", up);
        btn.removeEventListener("pointercancel", up);
        if (!g) { if (ev.type === "pointerup") autoSend(btn); return; }
        if (ev.type === "pointerup" && island.dataset.view === "drop") {
          send(btn, g, hotTile(ev.clientX, ev.clientY) || $("drop-android"));
          return;
        }
        // Dropped somewhere else: the file goes back to the desktop.
        const c = center(btn.querySelector(".dfile-icon"));
        g.style.transition = "left .35s cubic-bezier(.3,.7,.3,1), top .35s cubic-bezier(.3,.7,.3,1)";
        placeGhost(g, c.x, c.y);
        setTimeout(() => { g.remove(); btn.classList.remove("lifted"); }, 360);
        clearHot();
        setView("idle");
        releaseIsland();
      };
      btn.addEventListener("pointermove", move);
      btn.addEventListener("pointerup", up);
      btn.addEventListener("pointercancel", up);
    });
    // Keyboard (Enter/Space): no pointer events, just the click.
    btn.addEventListener("click", e => { if (e.detail === 0) autoSend(btn); });
  });
})();
