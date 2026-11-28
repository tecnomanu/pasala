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
  const ES = { "island.arrived": "Llegó de Android", "island.done": "Llegaron 3 fotos" };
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

  /* ---------- Hero: three photos fly from the phone into the island ---------- */
  const hero = document.getElementById("hero");
  const island = document.getElementById("island");
  const sheet = document.getElementById("sheet");
  const target = document.getElementById("target-mac");
  const trails = document.getElementById("trails");
  const slots = [...island.querySelectorAll(".slot")];
  const photos = [...document.querySelectorAll(".gallery [data-n]")];
  const kinds = ["p-sunset", "p-sea", "p-night"];
  const bar = document.getElementById("bar");
  const count = document.getElementById("count");
  const head = island.querySelector(".island-head b");
  const idleText = island.querySelector(".island-text");
  const idleThumb = island.querySelector(".island-thumb");
  const NS = "http://www.w3.org/2000/svg";

  const sleep = ms => new Promise(r => setTimeout(r, ms));
  let visible = true;
  let runId = 0;

  let idleKey = "island.connected";
  onLang = () => { idleText.textContent = t(idleKey); };
  function setIdle(key, thumb) {
    idleKey = key;
    idleText.textContent = t(key);
    idleThumb.className = "island-thumb" + (thumb ? " " + thumb : "");
    island.classList.toggle("has-thumb", !!thumb);
  }

  function reset() {
    island.classList.remove("is-open");
    sheet.classList.remove("up");
    target.classList.remove("tap");
    photos.forEach(p => p.classList.remove("picked", "gone"));
    slots.forEach(s => {
      s.className = "slot";
      s.querySelector(".photo")?.remove();
      s.querySelector(".ring-fill").style.strokeDashoffset = 94.25;
    });
    bar.style.width = "0";
    bar.parentElement.classList.remove("done");
    count.textContent = "0";
    head.dataset.i18n = "island.arriving";
    head.innerHTML = t("island.arriving");
    trails.replaceChildren();
    hero.querySelectorAll(".flyer").forEach(f => f.remove());
  }

  // Final frame, for reduced motion: the island open with all three photos in.
  function showStill() {
    reset();
    island.classList.add("is-open");
    slots.forEach((s, i) => {
      const ph = document.createElement("div");
      ph.className = "photo " + kinds[i];
      s.prepend(ph);
      s.classList.add("has-photo", "done");
    });
    bar.style.width = "100%";
    bar.parentElement.classList.add("done");
    count.textContent = "3";
    head.dataset.i18n = "island.arrived";
    head.innerHTML = t("island.arrived");
  }

  function rel(el) {
    const a = el.getBoundingClientRect(), h = hero.getBoundingClientRect();
    return { x: a.left - h.left, y: a.top - h.top, w: a.width, h: a.height };
  }

  async function fly(i, id) {
    const from = rel(photos[i]);
    const to = rel(slots[i]);
    const sx = from.x + from.w / 2, sy = from.y + from.h / 2;
    const ex = to.x + to.w / 2, ey = to.y + to.h / 2;
    // A wide arc that leans away from the island, like a paper plane coming around.
    const cx = (sx + ex) / 2 + (i - 1) * 90 + 120;
    const cy = Math.min(sy, ey) + (sy - ey) * 0.15;

    const path = document.createElementNS(NS, "path");
    path.setAttribute("d", `M${sx},${sy} Q${cx},${cy} ${ex},${ey}`);
    trails.appendChild(path);
    const len = path.getTotalLength();
    path.animate([{ opacity: 0 }, { opacity: .9 }], { duration: 200, fill: "forwards" });

    const flyer = document.createElement("div");
    flyer.className = "flyer " + kinds[i];
    flyer.style.cssText = `left:${sx - from.w / 2}px;top:${sy - from.h / 2}px;width:${from.w}px;height:${from.h}px`;
    hero.appendChild(flyer);
    photos[i].classList.add("gone");

    const frames = [];
    const N = 24;
    const scale = to.w / from.w;
    for (let k = 0; k <= N; k++) {
      const p = k / N;
      const pt = path.getPointAtLength(len * p);
      const s = 1 + (scale - 1) * p;
      const rot = Math.sin(p * Math.PI) * (i - 1 + 0.6) * 14;
      frames.push({ transform: `translate(${pt.x - sx}px, ${pt.y - sy}px) scale(${s}) rotate(${rot}deg)`, borderRadius: `${12 + p * 3}px` });
    }
    // Hide the trail behind the photo as it travels.
    const dash = path.animate([{ strokeDashoffset: 0 }, { strokeDashoffset: -11 * 6 }], { duration: 900, iterations: Infinity });
    await flyer.animate(frames, { duration: 950, easing: "cubic-bezier(.45,.05,.3,1)", fill: "forwards" }).finished.catch(() => {});
    if (id !== runId) return;

    flyer.remove();
    const ph = document.createElement("div");
    ph.className = "photo " + kinds[i];
    slots[i].prepend(ph);
    slots[i].classList.add("has-photo");
    slots[i].animate([{ transform: "scale(.8)" }, { transform: "scale(1.08)" }, { transform: "scale(1)" }], { duration: 420, easing: "cubic-bezier(.34,1.56,.64,1)" });
    path.animate([{ opacity: .9 }, { opacity: 0 }], { duration: 500, fill: "forwards" }).finished.then(() => { dash.cancel(); path.remove(); });
  }

  async function fillRing(i, id, ms) {
    const ring = slots[i].querySelector(".ring-fill");
    const start = performance.now();
    return new Promise(resolve => {
      const step = now => {
        if (id !== runId) return resolve();
        const p = Math.min(1, (now - start) / ms);
        ring.style.strokeDashoffset = 94.25 * (1 - p);
        progress[i] = p;
        bar.style.width = (progress.reduce((a, b) => a + b, 0) / 3 * 100) + "%";
        if (p < 1) requestAnimationFrame(step);
        else {
          slots[i].classList.add("done");
          count.textContent = String(slots.filter(s => s.classList.contains("done")).length);
          resolve();
        }
      };
      requestAnimationFrame(step);
    });
  }
  const progress = [0, 0, 0];

  async function loop() {
    const id = ++runId;
    const alive = () => id === runId;
    while (alive()) {
      reset();
      progress.fill(0);
      setIdle("island.connected", null);
      await sleep(1400); if (!alive()) return;

      // Pick three photos, share, tap the Mac.
      for (let i = 0; i < 3; i++) { photos[i].classList.add("picked"); await sleep(260); if (!alive()) return; }
      await sleep(300);
      sheet.classList.add("up");
      await sleep(800); if (!alive()) return;
      target.classList.add("tap");
      await sleep(380); if (!alive()) return;
      sheet.classList.remove("up");
      photos.forEach(p => p.classList.remove("picked"));

      island.classList.add("is-open");
      await sleep(650); if (!alive()) return;

      const rings = [];
      for (let i = 0; i < 3; i++) {
        await fly(i, id); if (!alive()) return;
        rings.push(fillRing(i, id, 900 + i * 350));
        await sleep(180);
      }
      await Promise.all(rings); if (!alive()) return;
      bar.style.width = "100%";
      bar.parentElement.classList.add("done");
      head.dataset.i18n = "island.arrived";
      head.innerHTML = t("island.arrived");
      await sleep(2200); if (!alive()) return;

      island.classList.remove("is-open");
      photos.forEach(p => p.classList.remove("gone"));
      setIdle("island.done", "p-sunset");
      await sleep(3600);
    }
  }

  if (reduce) {
    showStill();
  } else {
    // Only animate while the hero is on screen and the tab is visible.
    const start = () => { if (visible && !document.hidden) loop(); };
    const stop = () => { runId++; reset(); setIdle("island.connected", null); };
    new IntersectionObserver(([e]) => {
      const was = visible;
      visible = e.isIntersecting;
      if (visible && !was) start();
      if (!visible && was) stop();
    }, { threshold: 0.15 }).observe(hero);
    document.addEventListener("visibilitychange", () => { document.hidden ? stop() : start(); });
    let resizeTimer;
    addEventListener("resize", () => { clearTimeout(resizeTimer); resizeTimer = setTimeout(() => { stop(); start(); }, 250); });
    start();
  }
})();
