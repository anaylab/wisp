// The page's moving explanations: the hero's spoken line, the drifting requests, the notch
// walkthrough, the map of the Mac and the timer tile. Each loop runs only while it's on screen.
(function () {
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  function wait(milliseconds) { return new Promise(function (resolve) { window.setTimeout(resolve, milliseconds); }); }

  // Runs `loop` while `element` is on screen; `loop` checks `isRunning()` between beats and stops when it's false.
  function runWhileVisible(element, loop) {
    var running = false;
    var generation = 0;
    function start() {
      if (running) return;
      running = true;
      var myGeneration = ++generation;
      loop(function () { return running && myGeneration === generation; });
    }
    if (!("IntersectionObserver" in window)) { start(); return; }
    new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) start();
        else { running = false; generation += 1; }
      });
    }, { threshold: 0.25 }).observe(element);
  }

  async function typeInto(element, text, isRunning, millisecondsPerCharacter) {
    element.textContent = "";
    for (var index = 1; index <= text.length; index += 1) {
      if (!isRunning()) return false;
      element.textContent = text.slice(0, index);
      await wait(millisecondsPerCharacter + Math.random() * millisecondsPerCharacter * 0.8);
    }
    return true;
  }

  // ---- Hero: hold the keys and talk. Words land a few at a time at speaking pace, the level meter
  // follows the voice (quiet between words), and on release the bubble shows what Wisp did.
  var say = document.querySelector("[data-say]");
  if (say) {
    var sayText = say.querySelector("[data-say-text]");
    var sayResult = say.querySelector("[data-say-result]");
    var bars = Array.prototype.slice.call(say.querySelectorAll(".wave i"));
    var REQUESTS = [
      ["tidy my desk", "Safari left, Notes right"],
      ["text mom I'm running late", "Message ready for Mom"],
      ["what's due this week?", "3 things. The lab is first"],
      ["set a timer for 25 minutes", "Timer set for 25:00"]
    ];
    var speaking = false;
    function meter() {
      bars.forEach(function (bar) {
        var level = speaking ? 0.25 + Math.random() * 0.75 : 0.12;
        bar.style.transform = "scaleY(" + level.toFixed(2) + ")";
      });
    }
    if (reduceMotion) { say.classList.add("done"); }
    else {
      var meterTimer = null;
      runWhileVisible(say, async function (isRunning) {
        if (!meterTimer) meterTimer = window.setInterval(meter, 90);
        var index = 0;
        while (isRunning()) {
          var request = REQUESTS[index % REQUESTS.length];
          say.classList.remove("done");
          sayText.textContent = "";
          sayResult.textContent = request[1];
          await wait(900);
          say.classList.add("down");
          await wait(450);
          var words = request[0].split(" ");
          for (var wordIndex = 0; wordIndex < words.length && isRunning(); wordIndex += 1) {
            speaking = true;
            await wait(180 + Math.random() * 160);
            sayText.textContent = words.slice(0, wordIndex + 1).join(" ");
            speaking = Math.random() > 0.3;
            await wait(60 + Math.random() * 120);
          }
          speaking = false;
          await wait(500);
          say.classList.remove("down");
          await wait(650);
          say.classList.add("done");
          await wait(2600);
          index += 1;
        }
        speaking = false;
      });
    }
  }

  // ---- Drifting requests: each row's chips are doubled so the loop has no seam.
  Array.prototype.slice.call(document.querySelectorAll(".marquee .track")).forEach(function (track) {
    var copy = track.innerHTML;
    track.insertAdjacentHTML("beforeend", copy);
    Array.prototype.slice.call(track.children).slice(track.children.length / 2).forEach(function (chip) { chip.setAttribute("aria-hidden", "true"); });
  });

  // ---- How it works: listen, read, check, done.
  var stage = document.querySelector("[data-stage]");
  if (stage) {
    var stageText = stage.querySelector("[data-stage-text]");
    var cardText = stage.querySelector("[data-card-text]");
    var railItems = Array.prototype.slice.call(stage.querySelectorAll(".rail li"));
    var REQUEST = "email Sam the notes from today";
    var BODY = "Hi Sam, here are today’s notes: the lab moves to Thursday, and the draft is due Monday.";
    function showPhase(phase, seconds) {
      stage.dataset.phase = String(phase);
      railItems.forEach(function (item, index) {
        item.classList.toggle("on", index === phase);
        item.classList.toggle("past", index < phase);
        item.style.setProperty("--d", seconds + "s");
        var bar = item.querySelector("i");
        bar.style.animation = "none"; void bar.offsetWidth; bar.style.animation = "";
      });
    }
    if (reduceMotion) {
      stageText.textContent = REQUEST;
      cardText.textContent = BODY;
      showPhase(2, 1);
    } else runWhileVisible(stage, async function (isRunning) {
      while (isRunning()) {
        stage.classList.remove("aim", "press");
        cardText.textContent = "";
        showPhase(0, 3.4);
        await wait(400);
        if (!(await typeInto(stageText, REQUEST, isRunning, 55))) break;
        await wait(900);
        if (!isRunning()) break;
        showPhase(1, 2.4);
        await wait(2400);
        if (!isRunning()) break;
        showPhase(2, 4.2);
        await wait(500);
        if (!(await typeInto(cardText, BODY, isRunning, 14))) break;
        stage.classList.add("aim");
        await wait(1300);
        stage.classList.add("press");
        await wait(350);
        if (!isRunning()) break;
        showPhase(3, 2.6);
        stage.classList.remove("press");
        await wait(2600);
        stageText.textContent = "";
      }
    });
  }

  // ---- Privacy map: switch between everything inside and one step out to a cloud model.
  var map = document.querySelector("[data-map]");
  if (map) {
    var stateText = map.querySelector("[data-map-state]");
    var STATES = { local: "Everything stays inside", cloud: "Only the model step goes out, and Wisp tells you first" };
    Array.prototype.slice.call(map.querySelectorAll("[data-map-choice]")).forEach(function (button, index, buttons) {
      button.addEventListener("click", function () {
        var choice = button.dataset.mapChoice;
        map.dataset.map = choice;
        buttons.forEach(function (other) { other.setAttribute("aria-pressed", String(other === button)); });
        stateText.textContent = STATES[choice];
      });
    });
    if (reduceMotion) { var svg = map.querySelector("svg"); if (svg.pauseAnimations) svg.pauseAnimations(); }
  }
  if (reduceMotion) {
    Array.prototype.slice.call(document.querySelectorAll(".handoff")).forEach(function (svg) { if (svg.pauseAnimations) svg.pauseAnimations(); });
  }

  // ---- Timer tile: counts down in step with its ring (10 seconds standing in for 25 minutes).
  var countdown = document.querySelector("[data-countdown]");
  if (countdown && !reduceMotion) {
    var totalSeconds = Number(countdown.dataset.countdown);
    var startedAt = performance.now();
    runWhileVisible(countdown, async function (isRunning) {
      while (isRunning()) {
        var progress = ((performance.now() - startedAt) % 10000) / 10000;
        var left = Math.round(totalSeconds * (1 - progress));
        countdown.textContent = Math.floor(left / 60) + ":" + String(left % 60).padStart(2, "0");
        await wait(100);
      }
    });
  }
})();
