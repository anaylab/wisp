// A live replica of a chat in Wisp's window, drawn in HTML instead of a screenshot, so it is
// sharp at any size and its colours are exact. One story plays through it: you ask Wisp to
// plan your afternoon, it asks before adding a study block, answers with the plan, and later
// one of your jobs has something to tell you. Everything on screen is a function of one
// progress value (0–1), so scrolling back rewinds it. On the pinned page script.js sets the
// progress from the scroll; on the flat page (phones, touch) the story plays on its own while
// it's on screen.
function wispPreviewStart() {
  var host = document.querySelector("[data-app]");
  if (!host) return;

  var CANVAS_WIDTH = 1400;
  var QUESTION = "Plan my afternoon around the bio lab report";
  var UI = window.WispUI;
  var icon = UI.icon, RIBBON = UI.RIBBON;

  // The answer, as lines of [bold part, rest].
  var ANSWER = [
    ["", "Done. Your 2:00 study block is on the calendar, so the report fits before soccer:"],
    ["2:00 Results. ", "The table and graph first, with units and the averages."],
    ["2:30 Analysis. ", "Percent error against the expected value, and one line on what it means."],
    ["5:00 Soccer practice. ", "North field."],
    ["Tonight, discussion. ", "Two sources of error, then a short conclusion. It's due at 11:59 PM."]
  ];
  var ANSWER_LENGTH = ANSWER.reduce(function (total, line) { return total + line[0].length + line[1].length; }, 0);

  var PAST_CHATS = [
    { day: "Today", chats: [{ title: "Plan my afternoon around the bio lab", isNew: true }, { title: "Explain enzyme rates simply" }] },
    { day: "Yesterday", chats: [{ title: "Outline for my history essay" }, { title: "Tidy my desk" }] },
    { day: "Previous 7 days", chats: [{ title: "Reply to Ms. Rivera" }, { title: "Compare two laptops" }, { title: "Quiz me on chapter 6" }] }
  ];

  function comingUp(iconName, title, detail) {
    return '<div class="wa-coming-row">' + icon(iconName, 16) + title + "<span>" + detail + "</span></div>";
  }

  host.innerHTML =
    '<div class="wa">' +
      '<div class="wa-lights"><i></i><i></i><i></i></div>' +
      UI.sidebar("New chat", PAST_CHATS) +
      '<section class="wa-main">' +
        '<div class="wa-start">' +
          '<span class="wa-mark">' + RIBBON + "</span>" +
          "<h3 role='presentation'>Good afternoon</h3>" +
          '<div class="wa-ask"><span class="wa-ask-text" data-ask></span><span class="wa-caret"></span><span class="wa-wave"><i></i><i></i><i></i><i></i><i></i></span></div>' +
          '<p class="wa-hint">or hold <kbd>⌃</kbd> <kbd>⌥</kbd> anywhere and talk</p>' +
          '<div class="wa-coming"><p class="wa-coming-head">Coming up<span>Today</span></p>' +
            comingUp("list", "Bio lab report", "1 of 4 done") +
            comingUp("calendar", "Soccer practice", "5:00 PM · North field") +
            comingUp("bolt", "What's due", "Tomorrow 8:00 AM") +
          "</div>" +
        "</div>" +
        '<div class="wa-thread">' +
          '<p class="wa-question"><span>' + QUESTION + "</span></p>" +
          '<p class="wa-working">' + RIBBON + "<span data-working></span></p>" +
          '<div class="wa-answer" data-answer></div>' +
          '<div class="wa-reply-box">Ask a follow-up' + icon("send", 16) + "</div>" +
        "</div>" +
      "</section>" +
      '<div class="wa-island" data-island>' +
        '<span class="wa-notch"></span>' +
        '<span class="wa-flank wa-flank-left">' + RIBBON + "</span>" +
        '<span class="wa-flank wa-flank-right"><span class="wa-wave"><i></i><i></i><i></i><i></i><i></i></span><span class="wa-dots"><i></i><i></i><i></i></span></span>' +
        '<div class="wa-island-card wa-approve">' +
          '<p class="wa-island-kicker">' + RIBBON + "Wisp needs your OK</p>" +
          "<p><b>Add to Calendar</b><br>Study block: lab report · Today 2:00 – 3:00 PM</p>" +
          '<div class="wa-island-buttons"><span>Cancel</span><span class="wa-allow">Allow</span></div>' +
        "</div>" +
        '<div class="wa-island-card wa-reply">' +
          '<p class="wa-island-kicker">' + icon("bolt", 14) + "Canvas deadlines</p>" +
          "<p>New on Canvas: Bio quiz 4, due Friday.</p>" +
        "</div>" +
      "</div>" +
    "</div>";

  var poster = host.parentElement.querySelector(".poster");
  if (poster) poster.hidden = true;
  host.parentElement.classList.add("is-live");

  var app = host.firstChild;
  var ask = host.querySelector("[data-ask]");
  var answer = host.querySelector("[data-answer]");
  var working = host.querySelector("[data-working]");
  var island = host.querySelector("[data-island]");
  var spokenWords = QUESTION.split(" ");

  UI.fitCanvas(host, CANVAS_WIDTH);

  function setText(element, text) { if (element.textContent !== text) element.textContent = text; }
  function setState(name, isOn) { app.classList.toggle(name, isOn); }

  // The answer's lines, cut after `amount` of its characters.
  function answerHTML(amount) {
    var remaining = Math.round(ANSWER_LENGTH * amount);
    return ANSWER.map(function (line) {
      if (remaining <= 0) return "";
      var boldPart = line[0].slice(0, remaining);
      var rest = line[1].slice(0, Math.max(0, remaining - line[0].length));
      remaining -= line[0].length + line[1].length;
      return "<p>" + (boldPart ? "<b>" + boldPart + "</b>" : "") + rest + "</p>";
    }).join("");
  }

  var lastProgress = -1;
  function setProgress(progress) {
    if (Math.abs(progress - lastProgress) < 0.0005) return;
    lastProgress = progress;

    // 1. Holding ctrl+option: the page glows and the words come in as you say them.
    var isListening = progress >= 0.06 && progress < 0.3;
    var isHearing = progress >= 0.09 && progress < 0.3;
    var heardWordCount = Math.round(UI.between(progress, 0.09, 0.27) * spokenWords.length);
    setState("is-listening", isListening);
    setText(ask, isHearing ? spokenWords.slice(0, heardWordCount).join(" ") || "Listening…" : "Ask anything");
    ask.classList.toggle("is-placeholder", !isHearing);

    // 2. It becomes a chat. Wisp thinks, and asks before it touches the calendar.
    setState("has-asked", progress >= 0.3);
    setState("is-thinking", progress >= 0.3 && progress < 0.52);
    setText(working, progress < 0.38 ? "Reading your calendar" : "Adding a study block");

    // 3. The plan, typed out as it streams.
    var html = answerHTML(UI.between(progress, 0.52, 0.74));
    if (answer.innerHTML !== html) answer.innerHTML = html;

    // The notch: wraps itself while listening and thinking, asks for the calendar (Allow is
    // pressed), tucks away, and comes back when a job has news.
    var islandState = isListening ? "listening" : progress >= 0.3 && progress < 0.38 ? "thinking" :
      progress >= 0.38 && progress < 0.51 ? "approve" : progress >= 0.82 ? "reply" : "idle";
    if (island.dataset.state !== islandState) island.dataset.state = islandState;
    island.classList.toggle("allowed", progress >= 0.48);
  }

  window.WispPreview = { setProgress: setProgress };
  setProgress(0);

  // Without the pinned scroll scene, play the story on a loop while it's on screen.
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var playsOnItsOwn = reduceMotion || window.matchMedia("(max-width: 900px), (pointer: coarse)").matches;
  if (!playsOnItsOwn) return;
  if (reduceMotion) { setProgress(1); return; }
  var STORY_SECONDS = 12;
  var HOLD_SECONDS = 3;
  var isVisible = false;
  var startedAt = 0;
  function tick(now) {
    if (!isVisible) return;
    if (!startedAt) startedAt = now;
    var seconds = ((now - startedAt) / 1000) % (STORY_SECONDS + HOLD_SECONDS);
    setProgress(Math.min(1, seconds / STORY_SECONDS));
    window.requestAnimationFrame(tick);
  }
  if ("IntersectionObserver" in window) {
    new IntersectionObserver(function (entries) {
      var wasVisible = isVisible;
      isVisible = entries[0].isIntersecting;
      if (isVisible && !wasVisible) window.requestAnimationFrame(tick);
    }, { threshold: 0.3 }).observe(host);
  } else {
    setProgress(1);
  }
}
window.wispWhenIdle(wispPreviewStart);

