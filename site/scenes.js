// Live replicas of the page's other footage: the two films in "A day" (a Wisp window,
// scrubbed by the scroll) and the six reel cards (a Mac desktop with Wisp's notch island,
// looping while the card is on screen). Like the hero, each scene draws everything from one
// progress value between 0 and 1, so scrolling back rewinds it and nothing drifts.
function wispScenesStart() {
  var UI = window.WispUI;
  if (!UI) return;
  var icon = UI.icon, RIBBON = UI.RIBBON, between = UI.between, along = UI.along;

  // ---------- Small helpers shared by every scene ----------

  function setClass(element, name, isOn) { if (element.classList.contains(name) !== isOn) element.classList.toggle(name, isOn); }
  function setText(element, text) { if (element.textContent !== text) element.textContent = text; }
  function setHTML(element, html) { if (element.__html !== html) { element.__html = html; element.innerHTML = html; } }
  function escapeText(text) { return text.replace(/&/g, "&amp;").replace(/</g, "&lt;"); }
  function within(progress, ranges) {
    for (var index = 0; index < ranges.length; index++) if (progress >= ranges[index][0] && progress < ranges[index][1]) return true;
    return false;
  }

  // Rich text that streams in: lines of [text, isBold] runs, cut after `amount` of the characters.
  function streamRich(lines, amount) {
    var total = 0;
    lines.forEach(function (line) { line.forEach(function (run) { total += run[0].length; }); });
    var remaining = Math.round(total * amount);
    var html = [];
    for (var lineIndex = 0; lineIndex < lines.length && remaining > 0; lineIndex++) {
      var lineHTML = "";
      lines[lineIndex].forEach(function (run) {
        if (remaining <= 0) return;
        var shown = escapeText(run[0].slice(0, remaining));
        remaining -= run[0].length;
        lineHTML += run[1] ? "<b>" + shown + "</b>" : shown;
      });
      html.push(lineHTML || "&nbsp;");
    }
    var isStreaming = amount > 0 && amount < 1;
    return html.map(function (line, index) {
      return "<p>" + line + (isStreaming && index === html.length - 1 ? '<i class="lv-caret"></i>' : "") + "</p>";
    }).join("");
  }
  function plain(text) { return text.split("\n").map(function (line) { return [[line, false]]; }); }

  // A pointer that travels between points and dips while it presses.
  function makePointer(canvas, designWidth) {
    var element = document.createElement("div");
    element.className = "lv-pointer";
    element.innerHTML = UI.POINTER;
    canvas.appendChild(element);
    return {
      // Where an element's centre is, in the canvas's own design pixels.
      centreOf: function (target, offsetX, offsetY) {
        var canvasBox = canvas.getBoundingClientRect();
        var box = target.getBoundingClientRect();
        var scale = designWidth / canvasBox.width;
        return [(box.left - canvasBox.left + box.width / 2) * scale + (offsetX || 0), (box.top - canvasBox.top + box.height / 2) * scale + (offsetY || 0)];
      },
      place: function (point, isPressed, isHidden) {
        element.style.transform = "translate(" + (point[0] - 3).toFixed(1) + "px," + (point[1] - 3).toFixed(1) + "px) scale(" + (isPressed ? 0.86 : 1) + ")";
        setClass(element, "hidden", !!isHidden);
      }
    };
  }

  // Path stops whose points may be elements; resolved every frame so layout changes don't matter.
  function resolveStops(pointer, stops) {
    return stops.map(function (stop) {
      var point = stop[1];
      if (point && point.nodeType) point = pointer.centreOf(point, stop[2], stop[3]);
      return [stop[0], point[0], point[1]];
    });
  }

  // ---------- Wisp's window, used by the two films ----------

  var PAST_CHATS = [
    { day: "Today", chats: [{ title: "Explain enzyme rates simply" }] },
    { day: "Yesterday", chats: [{ title: "Outline for my history essay" }, { title: "Tidy my desk" }] },
    { day: "Previous 7 days", chats: [{ title: "Reply to Ms. Rivera" }, { title: "Compare two laptops" }, { title: "Quiz me on chapter 6" }] }
  ];

  function wispWindow(activePlace, mainHTML) {
    return '<div class="wa ws">' +
      '<div class="wa-lights"><i></i><i></i><i></i></div>' +
      UI.sidebar(activePlace, PAST_CHATS) +
      '<section class="wa-main ws-main">' +
        '<div class="ws-tabs"><span class="on">Jobs</span><span>Workflows</span></div>' +
        mainHTML +
      "</section>" +
    "</div>";
  }

  // ---------- The Jobs page, shared by its two films ----------

  var SAY_IT = "Say it: “every weekday at 8, tell me what's due”";

  // One job in the list: a play button and a switch, or just Run for one you start yourself.
  function jobRow(iconName, title, detail, options) {
    options = options || {};
    return '<div class="ws-job ' + (options.className || "") + '"><div class="ws-job-head"><span class="ws-job-icon">' + icon(iconName, 15) + "</span>" +
      '<span class="ws-job-text"><b>' + title + "</b><span data-detail>" + detail + "</span></span>" + icon("right", 14) +
      (options.isManual ? '<span class="ws-job-run">Run</span>' : '<span class="ws-play">' + icon("play", 10) + '</span><span class="ws-toggle"></span>') +
      "</div>" + (options.bodyHTML || "") + "</div>";
  }
  function groupTitle(title, count) { return '<p class="ws-list-head">' + title + " <i data-count>" + count + "</i></p>"; }
  function sayBar() {
    return '<div class="ws-say" data-say-bar>' + icon("bubble", 16) + '<span class="placeholder" data-say>' + SAY_IT + '</span><i class="lv-caret" data-say-caret></i>' +
      '<span class="ws-say-send" data-say-send>' + icon("send", 13) + '</span><span class="ws-say-new">' + icon("plus", 13) + "New</span></div>";
  }
  var ON_YOUR_ASK = groupTitle("When you ask", 2) + jobRow("pencil", "Draft a reply", "When you run it", { isManual: true }) +
    jobRow("list", "Summarize this page", "When you run it", { isManual: true });

  // ---------- Film: a job prepares a text and waits for your OK ----------

  var FIRST_WORDING = "Library at 6 today? I'll bring the chapter 7 notes.";
  var EDITED_WORDING = "Library at 6:30 today? I'll bring the chapter 7 notes.";
  var EDIT_AT = "Library at 6".length;

  function jobsScene(canvas) {
    var heldCard = '<div class="ws-held" data-held><div class="ws-held-inner">' +
      '<p class="ws-held-source">Prepared just now · Expires tomorrow 4:00 PM</p>' +
      '<p class="ws-held-to"><i>To</i>Maya Chen</p>' +
      '<p class="ws-held-label">Message</p><p class="ws-held-field" data-wording></p>' +
      '<div class="ws-held-foot"><span>No</span><span class="ws-save" data-send>Send</span></div></div></div>';
    canvas.innerHTML = wispWindow("Jobs",
      '<div class="ws-auto">' + sayBar() +
        '<div class="ws-fold" data-needs-you><div>' + groupTitle("Needs you", 1) +
          jobRow("bubble", "Study group text", "Every Thursday at 4:00 PM", { bodyHTML: heldCard, className: "ws-needs-you" }) + "</div></div>" +
        '<p class="ws-list-head">Runs on its own <i data-own-count>4</i></p>' +
        '<div class="ws-fold open" data-own-row><div>' + jobRow("bubble", "Study group text", "Every Thursday at 4:00 PM · next Today 4:00 PM", { className: "ws-text-job" }) + "</div></div>" +
        jobRow("clock", "What's due", "Every weekday at 8:00 AM · next Tomorrow 8:00 AM") +
        jobRow("calendar", "Meeting prep", "10 minutes before a meeting") +
        jobRow("bell", "Canvas deadlines", "When something new is on Canvas") +
        ON_YOUR_ASK +
      "</div>");

    var find = function (selector) { return canvas.querySelector(selector); };
    var app = find(".wa");
    var pointer = makePointer(app, 1400);
    var needsYou = find("[data-needs-you]"), ownRow = find("[data-own-row]"), ownCount = find("[data-own-count]");
    var textJob = find(".ws-text-job"), textJobDetail = textJob.querySelector("[data-detail]");
    var wording = find("[data-wording]"), send = find("[data-send]"), jobsPlace = find('[data-place="Jobs"]');

    return function (progress) {
      // Its time comes: the job runs by itself, then moves up to Needs you with the text it wrote.
      var isRunning = progress >= 0.08 && progress < 0.24;
      var isWaiting = progress >= 0.24 && progress < 0.8;
      var isSent = progress >= 0.8;
      setClass(textJob, "running", isRunning);
      setText(textJobDetail, isSent ? "Every Thursday at 4:00 PM · next Thu 4:00 PM · Text message: Sent" :
        isRunning ? "Working…" : "Every Thursday at 4:00 PM · next Today 4:00 PM");
      setClass(textJob, "glint", isSent && progress < 0.92);
      setClass(needsYou, "open", isWaiting);
      setClass(ownRow, "open", !isWaiting);
      setClass(jobsPlace, "needs-you", isWaiting);
      setText(ownCount, isWaiting ? "3" : "4");

      // You change the time, then press Send.
      var isEditing = progress >= 0.46 && progress < 0.7;
      var added = EDITED_WORDING.length - FIRST_WORDING.length;
      var typed = Math.round(added * between(progress, 0.52, 0.6));
      setClass(wording, "focused", isEditing);
      setHTML(wording, EDITED_WORDING.slice(0, EDIT_AT + typed) + (isEditing ? '<i class="lv-caret"></i>' : "") + FIRST_WORDING.slice(EDIT_AT));
      setClass(send, "pressed", within(progress, [[0.765, 0.8]]));

      var stops = resolveStops(pointer, [[0, [1080, 700]], [0.34, [1080, 640]], [0.45, wording, -215, 6], [0.62, wording, -205, 30],
        [0.75, send], [0.8, send], [1, [1130, 700]]]);
      pointer.place(along(stops, progress), within(progress, [[0.455, 0.475], [0.765, 0.8]]));
    };
  }

  // ---------- Film: a job, said once ----------

  var SAID = "every weekday at 8, tell me what's due";
  var CHIPS = [["clock", "When", "Every weekday at 8:00 AM"], ["calendar", "From", "Canvas, next 3 days"], ["card", "To", "Notch card"],
    ["cloud", "Model", "Claude"], ["check", "May do", "Only read"], ["bell", "Tell me", "Every time"]];

  function automateScene(canvas) {
    canvas.innerHTML = wispWindow("Jobs",
      '<div class="ws-auto">' + sayBar() +
        '<div class="ws-draft" data-draft><div class="ws-draft-inner">' +
          '<div class="ws-draft-head">' + icon("bolt", 17) + "<b>What's due</b></div>" +
          '<p class="ws-draft-body">Tell me what\'s due</p>' +
          '<div class="ws-chips">' + CHIPS.map(function (chip, index) {
            return '<span class="ws-chip" data-chip="' + index + '">' + icon(chip[0], 15) + "<span><i>" + chip[1] + "</i>" + chip[2] + "</span>" + icon("chevron", 12) + "</span>";
          }).join("") + "</div>" +
          '<div class="ws-leaves" data-leaves><p class="ws-leaves-head">' + icon("cloud", 16) + "This leaves your Mac</p>" +
            "<p>Canvas, next 3 days would be sent to Claude each run.</p>" +
            '<p class="ws-allow">Allow this <span class="ws-toggle off" data-allow></span></p><p class="ws-leaves-note" data-leaves-note>Until you allow it, this job won\'t run.</p></div>' +
          '<div class="ws-draft-foot"><span>' + icon("flask", 14) + 'Test run</span><span class="ws-cancel">Cancel</span><span class="ws-save" data-save>Save</span></div>' +
        "</div></div>" +
        groupTitle("Runs on its own", 3) +
        '<div class="ws-fold" data-new-job><div>' + jobRow("clock", "What's due", "Every weekday at 8:00 AM · next Tomorrow 8:00 AM") + "</div></div>" +
        jobRow("list", "Daily checklist", "Every day at 7:30 AM · next Tomorrow 7:30 AM") +
        jobRow("flag", "Weekly review", "Every Sunday at 6:00 PM · next Sun 6:00 PM") +
        jobRow("calendar", "Meeting prep", "10 minutes before a meeting") +
        ON_YOUR_ASK +
      "</div>");

    var find = function (selector) { return canvas.querySelector(selector); };
    var app = find(".wa");
    var pointer = makePointer(app, 1400);
    var bar = find("[data-say-bar]"), say = find("[data-say]"), caret = find("[data-say-caret]"), send = find("[data-say-send]");
    var draft = find("[data-draft]"), leaves = find("[data-leaves]"), allow = find("[data-allow]"), save = find("[data-save]"), count = find("[data-count]");
    var newJob = find("[data-new-job]"), newJobRow = newJob.querySelector(".ws-job");
    var chips = Array.prototype.slice.call(canvas.querySelectorAll("[data-chip]"));

    return function (progress) {
      // You click the bar and say it.
      var isFocused = progress >= 0.1 && progress < 0.38;
      var isSaved = progress >= 0.9;
      var typed = progress < 0.38 ? SAID.slice(0, Math.round(SAID.length * between(progress, 0.12, 0.32))) : "";
      setClass(bar, "focused", isFocused);
      setClass(caret, "shown", isFocused);
      setText(say, typed || SAY_IT);
      setClass(say, "placeholder", !typed);
      setClass(send, "ready", typed.length > 0);
      setClass(send, "pressed", within(progress, [[0.36, 0.39]]));

      // It becomes a card you can check, one field at a time.
      setClass(draft, "open", progress >= 0.38 && !isSaved);
      chips.forEach(function (chip, index) {
        var appearsAt = 0.43 + index * 0.04;
        setClass(chip, "shown", progress >= appearsAt);
        setClass(chip, "glint", progress >= appearsAt && progress < appearsAt + 0.06);
      });

      // Canvas would go to a cloud model, so it asks, and you allow it.
      setClass(leaves, "shown", progress >= 0.68);
      setClass(allow, "off", progress < 0.79);
      setClass(save, "pressed", within(progress, [[0.87, 0.9]]));

      // Saved: the card folds into the list.
      setClass(newJob, "open", isSaved);
      setClass(newJobRow, "glint", isSaved && progress < 0.98);
      setText(count, isSaved ? "4" : "3");

      var stops = resolveStops(pointer, [[0, [980, 560]], [0.08, bar, -120, 0], [0.32, bar, -120, 6], [0.36, send], [0.4, send],
        [0.6, [1060, 470]], [0.77, allow], [0.81, allow], [0.87, save], [0.92, save], [1, [1150, 640]]]);
      pointer.place(along(stops, progress), within(progress, [[0.1, 0.12], [0.36, 0.39], [0.78, 0.8], [0.87, 0.9]]));
    };
  }

  // ---------- The Mac desktop, used by the reel ----------

  // macOS window chrome around a light app.
  function macWindow(name, title, bodyHTML, style) {
    return '<div class="mw" data-window="' + name + '" style="' + style + '"><div class="mw-bar"><span class="mw-lights"><i></i><i></i><i></i></span>' +
      '<span class="mw-title">' + title + "</span></div>" + bodyHTML + "</div>";
  }

  function textEditBody(documentHTML) {
    return '<div class="te-tools"><span>¶ ⌄</span><span class="te-group"><b data-tool="bold">B</b><i>I</i><u>U</u><s>S</s></span><span class="te-swatch"></span>' +
      '<span class="te-select">Helvetica</span><span class="te-select">Regular</span><span class="te-select">28</span>' +
      '<span class="te-group te-align"><em data-tool="left">' + alignIcon("left") + '</em><em data-tool="center">' + alignIcon("center") + "</em><em>" + alignIcon("right") + "</em></span>" +
      '<span class="te-select">1.0</span></div>' +
      '<div class="te-ruler"></div><div class="te-doc" data-doc>' + documentHTML + "</div>";
  }
  function alignIcon(kind) {
    var lines = kind === "center" ? "M5 7h14M8 11h8M5 15h14M8 19h8" : kind === "right" ? "M5 7h14M10 11h9M5 15h14M10 19h9" : "M5 7h14M5 11h9M5 15h14M5 19h9";
    return '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="' + lines + '"/></svg>';
  }

  // The notch island: listens (with the words as you say them), thinks, guides, asks or answers.
  function islandHTML() {
    return '<div class="isl" data-island><span class="isl-notch"></span>' +
      '<span class="isl-left">' + RIBBON + '</span><span class="isl-right"><span class="isl-wave"><i></i><i></i><i></i><i></i><i></i></span><span class="isl-dots"><i></i><i></i><i></i></span></span>' +
      '<div class="isl-body" data-island-body></div></div>';
  }
  function makeIsland(desktop) {
    var island = desktop.querySelector("[data-island]");
    var body = desktop.querySelector("[data-island-body]");
    var lastKey = "";
    return function (state, key, html, flash) {
      if (island.dataset.state !== state) island.dataset.state = state;
      setClass(island, "flash", !!flash);
      if (key !== lastKey) {
        lastKey = key;
        body.innerHTML = html || "";
        // Grow to fit what it now holds; the CSS transition animates the change.
        var height = state === "think" || state === "idle" ? 32 : body.offsetHeight + 46;
        island.style.height = height + "px";
      }
    };
  }
  function heard(text, amount) {
    var words = text.split(" ");
    var shown = words.slice(0, Math.max(1, Math.round(words.length * amount))).join(" ");
    return '<p class="isl-heard">' + escapeText(shown) + '<i class="lv-caret"></i></p>';
  }
  function replyCard(text, kicker) {
    return '<p class="isl-kicker">' + RIBBON + (kicker || "Wisp") + "</p><p>" + text + "</p>";
  }

  function desktop(canvas, wall, appName, contentHTML) {
    canvas.innerHTML = '<div class="dk" style="' + wall + '">' +
      '<div class="dk-menubar"><span class="dk-apple"></span><b>' + appName + "</b><span>File</span><span>Edit</span><span>Format</span><span>View</span><span>Window</span><span>Help</span>" +
      '<span class="dk-right">' + RIBBON + '<span>Tue 9:41 AM</span></span></div>' + contentHTML + islandHTML() + "</div>";
    var root = canvas.querySelector(".dk");
    return { root: root, find: function (selector) { return root.querySelector(selector); }, island: makeIsland(root), pointer: makePointer(root, 1280),
      camera: function (stops, progress) { aimCamera(root, stops, progress); } };
  }

  // The reel cards are small, so each scene's camera eases in on where the action is, like a
  // screen recording edited with zooms. Stops are [progress, centre x, centre y, zoom].
  function aimCamera(root, stops, progress) {
    var view = stops[stops.length - 1].slice(1);
    for (var index = 0; index < stops.length - 1; index++) {
      var from = stops[index], to = stops[index + 1];
      if (progress < from[0]) { view = from.slice(1); break; }
      if (progress <= to[0]) {
        var amount = UI.smooth(between(progress, from[0], to[0]));
        view = [1, 2, 3].map(function (key) { return from[key] + (to[key] - from[key]) * amount; });
        break;
      }
    }
    var zoom = view[2];
    var shiftX = UI.clamp(640 - view[0] * zoom, 1280 - 1280 * zoom, 0);
    var shiftY = UI.clamp(360 - view[1] * zoom, 720 - 720 * zoom, 0);
    root.style.transform = "translate(" + shiftX.toFixed(2) + "px," + shiftY.toFixed(2) + "px) scale(" + zoom.toFixed(4) + ")";
  }
  var WIDE = [640, 360, 1];
  function shot(progress, view) { return [progress, view[0], view[1], view[2]]; }
  var ON_ISLAND = [640, 110, 1.9];

  var WALLS = {
    violet: "--w1:#6E5BFF;--w2:#FF6FA3;--w3:#FFB45E;--w4:#1C1E4E",
    ocean: "--w1:#2EC5FF;--w2:#6E5BFF;--w3:#58E0B0;--w4:#0F2347",
    sunset: "--w1:#FF7A59;--w2:#C04BFF;--w3:#FFD25E;--w4:#2A1440",
    mint: "--w1:#3DDC97;--w2:#3D7CF6;--w3:#B98CFF;--w4:#0E2A35",
    berry: "--w1:#FF4F8B;--w2:#7B5CFF;--w3:#38C7FF;--w4:#22103A",
    dawn: "--w1:#FFB347;--w2:#FF5E8A;--w3:#6E7BFF;--w4:#2B1838"
  };

  var NOTES_DOCUMENT = '<p class="te-big">Meeting notes</p><p class="te-big">Ship the README today</p>';

  // ---------- Reel: email, drafted ----------

  var EMAIL_BODY = "Hi Sam,\n\nWould it be possible to move Friday's launch review to Monday? Let me know if that works for you, and if so, what time suits you best.\n\nThanks for being flexible.\n\nAnay";
  function emailScene(canvas) {
    var scene = desktop(canvas, WALLS.violet, "TextEdit",
      macWindow("notes", "Launch checklist", textEditBody(NOTES_DOCUMENT), "left:90px;top:120px;width:640px;height:440px") +
      '<div class="em" data-email><div class="em-head"><b>New email</b>' + icon("x", 14) + "</div>" +
        '<div class="em-field"><i>To</i><span>Sam Chen &lt;sam@example.com&gt;</span><em>Cc</em></div>' +
        '<div class="em-field"><i>Subject</i><span data-subject></span></div>' +
        '<div class="em-body" data-body></div>' +
        '<div class="em-foot"><span class="em-more">More ⌄</span><span class="em-from">Sends from your Mail account</span><span class="em-discard">Discard</span>' +
        '<span class="em-send" data-send>Send <i>⌘↩</i></span></div></div>');
    var email = scene.find("[data-email]"), subject = scene.find("[data-subject]"), body = scene.find("[data-body]"), send = scene.find("[data-send]");
    return function (progress) {
      scene.camera([shot(0, WIDE), shot(0.05, ON_ISLAND), shot(0.32, ON_ISLAND), shot(0.4, [820, 330, 1.45]), shot(0.76, [820, 330, 1.45]), shot(0.8, [900, 480, 1.6]), shot(0.86, [900, 480, 1.6]), shot(0.9, ON_ISLAND), shot(1, ON_ISLAND)], progress);
      var spoken = "draft an email to Sam moving Friday's launch review to Monday";
      if (progress < 0.04 || progress >= 0.4 && progress < 0.86) scene.island("idle", "idle");
      else if (progress < 0.3) scene.island("listen", "listen" + Math.round(between(progress, 0.05, 0.28) * 20), heard(spoken, between(progress, 0.05, 0.28)));
      else if (progress < 0.4) scene.island("think", "think");
      else scene.island("reply", "sent", replyCard("Sent to Sam Chen.", "Wisp · Mail"), true);
      setClass(email, "shown", progress >= 0.38 && progress < 0.88);
      setClass(email, "sending", progress >= 0.86);
      setText(subject, "Moving Friday's launch review to Monday".slice(0, Math.round(39 * between(progress, 0.42, 0.5))));
      var writing = between(progress, 0.5, 0.74);
      setClass(body, "writing", progress >= 0.4 && writing === 0);
      setHTML(body, writing > 0 ? streamRich(plain(EMAIL_BODY), writing) : '<p class="em-writing">Writing…</p>');
      setClass(send, "pressed", within(progress, [[0.82, 0.86]]));
      var stops = resolveStops(scene.pointer, [[0, [980, 640]], [0.5, [1010, 600]], [0.76, [1000, 620]], [0.81, send], [0.9, send], [1, [1060, 660]]]);
      scene.pointer.place(along(stops, progress), within(progress, [[0.82, 0.86]]));
    };
  }

  // ---------- Reel: an errand in your browser ----------

  function browserScene(canvas) {
    var article = '<div class="wk" data-page><div class="wk-top"><span class="wk-logo">Wikipedia</span><span class="wk-search">Search</span></div>' +
      '<h4 role="presentation">Enigma machine</h4><p class="wk-tabs"><b>Article</b><span>Talk</span><em>Read</em><em>Edit</em><em>View history</em></p>' +
      '<div class="wk-cols"><div><p>The <b>Enigma machine</b> is a cipher device developed in the early twentieth century and used to protect military and diplomatic messages.</p>' +
      "<p>Each key press sent current through a set of rotating wheels, so the same letter came out differently every time. Operators set the wheels each day from a shared key sheet.</p>" +
      "<p>Codebreakers in Poland and later at Bletchley Park found weaknesses in how it was used, and reading its traffic shaped the course of the Second World War.</p></div>" +
      '<figure class="wk-figure"><svg viewBox="0 0 120 90" aria-hidden="true"><rect x="8" y="22" width="104" height="60" rx="6" fill="#3B3227"/><rect x="14" y="10" width="92" height="22" rx="4" fill="#5C4D3A"/>' +
      '<g fill="#E9E1CF">' + Array.apply(null, Array(24)).map(function (_, index) { return '<circle cx="' + (22 + (index % 8) * 11) + '" cy="' + (44 + Math.floor(index / 8) * 11) + '" r="3.6"/>'; }).join("") +
      '</g><g fill="#C9A96B"><rect x="40" y="14" width="8" height="14" rx="2"/><rect x="56" y="14" width="8" height="14" rx="2"/><rect x="72" y="14" width="8" height="14" rx="2"/></g></svg>' +
      "<figcaption>An Enigma with three rotors.</figcaption></figure></div></div>";
    var scene = desktop(canvas, WALLS.ocean, "Google Chrome",
      '<div class="cr" data-chrome><div class="cr-tabs"><span class="mw-lights"><i></i><i></i><i></i></span>' +
        '<span class="cr-tab cr-user">Launch notes</span><span class="cr-tab cr-wisp" data-wisp-tab>' + RIBBON + "<span>Enigma machine</span></span><span class=\"cr-plus\">+</span></div>" +
        '<div class="cr-bar">' + icon("back", 16) + icon("right", 16) + icon("reload", 15) + '<span class="cr-omni" data-omni></span>' + icon("star", 15) + "</div>" +
        '<div class="cr-page"><div class="cr-blank" data-blank><p>Launch notes</p><span></span><span></span><span></span></div><div class="cr-loading" data-loading></div>' + article + "</div></div>" +
      '<div class="lv-agent" data-agent><svg width="22" height="22" viewBox="0 0 24 24"><path d="M3 3l17 7-7 2.5L10 20 3 3Z" fill="#8B5CF6" stroke="#fff" stroke-width="1.6" stroke-linejoin="round"/></svg><span>Reading the article</span></div>');
    var chrome = scene.find("[data-chrome]"), wispTab = scene.find("[data-wisp-tab]"), omni = scene.find("[data-omni]");
    var blank = scene.find("[data-blank]"), loading = scene.find("[data-loading]"), page = scene.find("[data-page]"), agent = scene.find("[data-agent]");
    var address = "en.wikipedia.org/wiki/Enigma_machine";
    return function (progress) {
      scene.camera([shot(0, WIDE), shot(0.05, ON_ISLAND), shot(0.3, ON_ISLAND), shot(0.36, [520, 150, 1.7]), shot(0.46, [520, 150, 1.7]), shot(0.52, [560, 360, 1.3]), shot(0.68, [600, 380, 1.3]), shot(0.74, [640, 130, 1.8]), shot(1, [640, 130, 1.8])], progress);
      var spoken = "open the Wikipedia page on the Enigma machine and sum it up";
      if (progress < 0.04 || progress >= 0.32 && progress < 0.7) scene.island("idle", "idle");
      else if (progress < 0.26) scene.island("listen", "l" + Math.round(between(progress, 0.05, 0.24) * 20), heard(spoken, between(progress, 0.05, 0.24)));
      else if (progress < 0.32) scene.island("think", "think");
      else scene.island("reply", "summary", replyCard("I'm on the Enigma machine page. It was a rotor cipher machine that changed every letter as you typed. Breaking it at Bletchley Park helped the Allies win the war.", "Wisp · Chrome"));
      var working = progress >= 0.32 && progress < 0.7;
      setClass(chrome, "rim", working);
      setClass(wispTab, "shown", progress >= 0.32);
      setClass(chrome, "wisp-tab", progress >= 0.32);
      var typed = between(progress, 0.34, 0.44);
      setText(omni, progress >= 0.32 ? address.slice(0, Math.round(address.length * typed)) : "notes.example.com/launch");
      setClass(blank, "hidden", progress >= 0.32);
      setClass(loading, "on", progress >= 0.44 && progress < 0.5);
      setClass(page, "shown", progress >= 0.48);
      var reading = between(progress, 0.52, 0.68);
      setClass(agent, "shown", progress >= 0.5 && progress < 0.7);
      agent.style.transform = "translate(" + (420 + reading * 260).toFixed(1) + "px," + (330 + Math.sin(reading * Math.PI * 3) * 6 + reading * 150).toFixed(1) + "px)";
      scene.pointer.place([1150, 650], false, false);
    };
  }

  // ---------- Reel: desk, tidied ----------

  function windowsScene(canvas) {
    var dictionary = '<div class="dict"><p class="dict-tabs"><span>All</span><span>Dictionary</span><span>Thesaurus</span><span>Apple</span><b>Wikipedia</b></p><p class="dict-hint">Type a word to look up in…</p><p class="dict-wiki">Wikipedia</p></div>';
    var scene = desktop(canvas, WALLS.sunset, "Finder",
      macWindow("dictionary", "Dictionary", dictionary, "") +
      macWindow("textedit", "Launch checklist", textEditBody('<p>Launch checklist</p><p>- Ship the README</p><p>- Record the demo</p>'), ""));
    var dictionaryWindow = scene.find('[data-window="dictionary"]'), textWindow = scene.find('[data-window="textedit"]');
    // Messy, then tiled: [left, top, width, height] in the desktop's pixels.
    var MESSY_DICTIONARY = [430, 150, 520, 380], MESSY_TEXT = [150, 250, 560, 360];
    var LEFT_HALF = [0, 30, 639, 690], RIGHT_HALF = [641, 30, 639, 690];
    function frame(element, from, to, amount) {
      var values = from.map(function (start, index) { return start + (to[index] - start) * amount; });
      element.style.left = values[0] + "px"; element.style.top = values[1] + "px";
      element.style.width = values[2] + "px"; element.style.height = values[3] + "px";
    }
    return function (progress) {
      scene.camera([shot(0, WIDE), shot(0.05, ON_ISLAND), shot(0.33, ON_ISLAND), shot(0.38, WIDE), shot(0.52, WIDE), shot(0.58, [640, 260, 1.35]), shot(1, [640, 260, 1.35])], progress);
      var spoken = "put Dictionary on the left and TextEdit on the right";
      if (progress < 0.04 || progress >= 0.36 && progress < 0.52) scene.island("idle", "idle");
      else if (progress < 0.34) scene.island("listen", "l" + Math.round(between(progress, 0.05, 0.3) * 20), heard(spoken, between(progress, 0.05, 0.3)));
      else if (progress < 0.36) scene.island("idle", "idle");
      else scene.island("reply", "done", replyCard("Done. Dictionary left, TextEdit right.", "Wisp · no model needed"), true);
      var tidy = UI.smooth(between(progress, 0.36, 0.5));
      frame(dictionaryWindow, MESSY_DICTIONARY, LEFT_HALF, tidy);
      frame(textWindow, MESSY_TEXT, RIGHT_HALF, tidy);
      setClass(dictionaryWindow, "front", progress >= 0.36);
      scene.pointer.place([1110, 600], false, false);
    };
  }

  // ---------- Reel: walked through it ----------

  function guideScene(canvas) {
    var scene = desktop(canvas, WALLS.mint, "TextEdit",
      macWindow("textedit", "Launch Checklist", textEditBody(NOTES_DOCUMENT), "left:150px;top:150px;width:980px;height:500px") +
      '<div class="gd-box" data-guide-box><span class="gd-badge" data-guide-badge>1</span><span class="gd-label" data-guide-label>Bold</span></div>');
    var bold = scene.find('[data-tool="bold"]'), center = scene.find('[data-tool="center"]'), doc = scene.find("[data-doc]");
    var box = scene.find("[data-guide-box]"), badge = scene.find("[data-guide-badge]"), label = scene.find("[data-guide-label]");
    function checklist(stepOneDone, stepTwoDone) {
      function step(number, title, hint, isDone, isActive) {
        return '<div class="gd-step' + (isDone ? " done" : "") + (isActive ? " active" : "") + '"><span>' + (isDone ? icon("check", 11) : number) + "</span><p><b>" + title + "</b>" + (isActive ? "<i>" + hint + "</i>" : "") + "</p></div>";
      }
      return step(1, "Click Bold", "Click the highlighted spot.", stepOneDone, !stepOneDone) +
        step(2, "Click Align Center", "Click the highlighted spot.", stepTwoDone, stepOneDone && !stepTwoDone) +
        '<div class="isl-buttons"><span class="isl-primary">Do it for me</span><span>Next</span><span>Stop</span></div>';
    }
    return function (progress) {
      scene.camera([shot(0, WIDE), shot(0.05, ON_ISLAND), shot(0.22, ON_ISLAND), shot(0.28, [470, 160, 1.6]), shot(0.5, [470, 160, 1.6]), shot(0.58, [560, 170, 1.55]), shot(0.72, [560, 170, 1.55]), shot(0.8, [640, 220, 1.4]), shot(1, [640, 220, 1.4])], progress);
      var spoken = "how do I make this bold and centered";
      var stepOneDone = progress >= 0.43, stepTwoDone = progress >= 0.67;
      if (progress < 0.04) scene.island("idle", "idle");
      else if (progress < 0.2) scene.island("listen", "l" + Math.round(between(progress, 0.05, 0.18) * 20), heard(spoken, between(progress, 0.05, 0.18)));
      else if (progress < 0.24) scene.island("think", "think");
      else if (progress < 0.74) scene.island("guide", "g" + stepOneDone + stepTwoDone, checklist(stepOneDone, stepTwoDone));
      else scene.island("reply", "done", replyCard("All done. It's bold and centered.", "Wisp · walkthrough"), true);
      setClass(doc, "bold", stepOneDone);
      setClass(doc, "centered", stepTwoDone);
      setClass(bold, "on", stepOneDone);
      setClass(center, "on", stepTwoDone);
      var target = stepOneDone ? center : bold;
      var targetBox = scene.pointer.centreOf(target);
      setClass(box, "shown", progress >= 0.24 && progress < 0.72);
      box.style.transform = "translate(" + (targetBox[0] - 17).toFixed(1) + "px," + (targetBox[1] - 15).toFixed(1) + "px)";
      setText(badge, stepOneDone ? "2" : "1");
      setText(label, stepOneDone ? "Align Center" : "Bold");
      var stops = resolveStops(scene.pointer, [[0, [760, 560]], [0.28, [700, 520]], [0.38, bold, 2, 2], [0.46, bold, 2, 2], [0.56, center, 2, 2], [0.7, center, 2, 2], [0.8, [820, 500]], [1, [840, 520]]]);
      scene.pointer.place(along(stops, progress), within(progress, [[0.4, 0.43], [0.64, 0.67]]));
    };
  }

  // ---------- Reel: homework, worked ----------

  var WORKING = ["3x + 7 = 22", "3x = 22 − 7", "3x = 15", "x = 15 ÷ 3", "x = 5"];
  function mathScene(canvas) {
    var scene = desktop(canvas, WALLS.berry, "TextEdit",
      macWindow("homework", "Homework 4", textEditBody('<p class="te-big">Homework 4</p><p class="te-mid">Solve for x:</p><p class="te-big te-equation">3x + 7 = 22</p>'), "left:110px;top:90px;width:1060px;height:590px") +
      '<div class="hw" data-working>' + WORKING.map(function (line, index) { return '<p class="hw-line" data-line="' + index + '"><span>' + line + "</span></p>"; }).join("") +
      '<svg class="hw-circle" viewBox="0 0 200 80" aria-hidden="true"><path data-circle d="M30 44C26 18 90 8 140 14S196 38 178 56 80 76 44 64 18 38 52 26" fill="none" stroke="#3D7CF6" stroke-width="3.2" stroke-linecap="round" pathLength="1"/></svg></div>');
    var lines = Array.prototype.slice.call(canvas.querySelectorAll("[data-line]"));
    var circle = scene.find("[data-circle]");
    return function (progress) {
      scene.camera([shot(0, WIDE), shot(0.05, ON_ISLAND), shot(0.26, ON_ISLAND), shot(0.32, [620, 380, 1.4]), shot(0.84, [640, 390, 1.45]), shot(0.9, [640, 200, 1.5]), shot(1, [640, 200, 1.5])], progress);
      var spoken = "walk me through this one";
      if (progress < 0.04) scene.island("idle", "idle");
      else if (progress < 0.18) scene.island("listen", "l" + Math.round(between(progress, 0.05, 0.16) * 10), heard(spoken, between(progress, 0.05, 0.16)));
      else if (progress < 0.27) scene.island("think", "think");
      else if (progress < 0.86) scene.island("idle", "idle");
      else scene.island("reply", "said", replyCard("Subtract 7 from both sides, then divide by 3. So x is 5.", "Wisp · said aloud"));
      lines.forEach(function (line, index) {
        var written = between(progress, 0.3 + index * 0.1, 0.38 + index * 0.1);
        line.style.setProperty("--written", written.toFixed(3));
        setClass(line, "shown", written > 0);
      });
      circle.style.strokeDashoffset = (1 - between(progress, 0.76, 0.84)).toFixed(3);
      scene.pointer.place([1140, 640], false, false);
    };
  }

  // ---------- Reel: you approve what matters ----------

  function approvalScene(canvas) {
    var scene = desktop(canvas, WALLS.dawn, "TextEdit",
      macWindow("textedit", "Launch Checklist", textEditBody(NOTES_DOCUMENT), "left:150px;top:190px;width:980px;height:470px"));
    var approvalHTML = function (seconds, pressed) {
      return '<p class="isl-kicker">' + RIBBON + 'Wisp needs your OK<span class="isl-count">' + seconds + "s</span></p>" +
        '<div class="ap-card"><p class="ap-title">' + icon("layers", 15) + "<b>Run Shortcut</b><span>Shortcuts</span></p>" +
        '<p class="ap-row"><span>Shortcut</span><b>Word of the Day</b></p><p class="ap-note">' + icon("sparkle", 12) + "Does whatever this shortcut is built to do</p></div>" +
        '<p class="ap-details">› Details</p>' +
        '<div class="isl-buttons isl-wide"><span>Cancel</span><span class="isl-primary' + (pressed ? " pressed" : "") + '" data-allow>Allow →</span></div><p class="ap-say">or just say yes</p>';
    };
    return function (progress) {
      scene.camera([shot(0, WIDE), shot(0.05, ON_ISLAND), shot(0.28, ON_ISLAND), shot(0.34, [640, 190, 1.75]), shot(0.7, [640, 190, 1.75]), shot(0.76, [640, 130, 1.8]), shot(1, [640, 130, 1.8])], progress);
      var spoken = "run my word of the day shortcut";
      var seconds = 45 - Math.floor(between(progress, 0.3, 0.66) * 6);
      var pressed = within(progress, [[0.62, 0.66]]);
      if (progress < 0.04) scene.island("idle", "idle");
      else if (progress < 0.2) scene.island("listen", "l" + Math.round(between(progress, 0.05, 0.18) * 12), heard(spoken, between(progress, 0.05, 0.18)));
      else if (progress < 0.28) scene.island("think", "think");
      else if (progress < 0.68) scene.island("approve", "a" + seconds + pressed, approvalHTML(seconds, pressed));
      else scene.island("reply", "done", replyCard("Word of the day: <b>sonder</b>, the sense that every passer-by has a life as full as your own.", "Wisp · Shortcuts"), true);
      var allow = scene.find("[data-allow]");
      var stops = resolveStops(scene.pointer, [[0, [900, 600]], [0.4, [880, 520]], [0.58, allow || [700, 330]], [0.68, allow || [700, 330]], [0.8, [900, 560]], [1, [920, 580]]]);
      scene.pointer.place(along(stops, progress), pressed);
    };
  }

  var SCENES = { jobs: jobsScene, automate: automateScene, email: emailScene, browser: browserScene, windows: windowsScene,
    guide: guideScene, math: mathScene, approval: approvalScene };

  // ---------- Starting the scenes ----------

  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var isFlat = reduceMotion || window.matchMedia("(max-width: 900px), (pointer: coarse)").matches;

  // Play a scene on a loop while it's on screen: the story, then a short hold on the end.
  function loopWhileVisible(host, setProgress, seconds) {
    if (reduceMotion) { setProgress(1); return; }
    var HOLD_SECONDS = 2.2;
    var isVisible = false, startedAt = 0;
    function tick(now) {
      if (!isVisible) return;
      if (!startedAt) startedAt = now;
      var elapsed = ((now - startedAt) / 1000) % (seconds + HOLD_SECONDS);
      setProgress(Math.min(1, elapsed / seconds));
      window.requestAnimationFrame(tick);
    }
    if (!("IntersectionObserver" in window)) { setProgress(1); return; }
    new IntersectionObserver(function (entries) {
      var wasVisible = isVisible;
      isVisible = entries[0].isIntersecting;
      if (isVisible && !wasVisible) { startedAt = 0; window.requestAnimationFrame(tick); }
    }, { threshold: 0.5 }).observe(host);
  }

  Array.prototype.slice.call(document.querySelectorAll("[data-live]")).forEach(function (host) {
    var makeScene = SCENES[host.dataset.live];
    if (!makeScene) return;
    var designWidth = parseInt(host.dataset.width, 10);
    var setProgress;
    try {
      setProgress = makeScene(host);
    } catch (error) {
      // Leave the poster showing if a scene can't be drawn.
      host.innerHTML = "";
      return;
    }
    UI.fitCanvas(host, designWidth);
    var frame = host.parentElement;
    var poster = frame.querySelector(".poster, img");
    if (poster) poster.hidden = true;
    frame.classList.add("is-live");
    var lastProgress = -1;
    host.setProgress = function (progress) {
      if (Math.abs(progress - lastProgress) < 0.0004) return;
      lastProgress = progress;
      setProgress(progress);
    };
    host.setProgress(0);
    // The films follow the scroll on the pinned page (script.js); everything else loops.
    if (host.dataset.scrub === undefined || isFlat) loopWhileVisible(host, host.setProgress, parseFloat(host.dataset.seconds) || 9);
  });
}
window.wispWhenIdle(wispScenesStart);

