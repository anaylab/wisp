// The page's small behaviours: the nav's hairline once you scroll, fade-up on scroll, the typed
// word in the headline, the hero replica playing on its own, feature filters and Copy.
(function () {
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  // Nav: transparent at the top, frosted with a hairline once the page moves.
  var nav = document.querySelector(".nav");
  function updateNav() { nav.classList.toggle("scrolled", window.scrollY > 8); }
  window.addEventListener("scroll", updateNav, { passive: true });
  updateNav();

  // Fade things up once as they come into view.
  var risers = Array.prototype.slice.call(document.querySelectorAll(".rise"));
  if ("IntersectionObserver" in window && !reduceMotion) {
    var riseObserver = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        entry.target.classList.add("in");
        riseObserver.unobserve(entry.target);
      });
    }, { rootMargin: "0px 0px -8% 0px" });
    risers.forEach(function (element) { riseObserver.observe(element); });
  } else {
    risers.forEach(function (element) { element.classList.add("in"); });
  }

  // The headline's last word is typed out, deleted and replaced, like someone editing beside you.
  var typedWord = document.querySelector("[data-typed]");
  if (typedWord && !reduceMotion) {
    var words = typedWord.dataset.words.split(",");
    var wordIndex = 0;
    var shownLength = words[0].length;
    var isDeleting = false;
    function step() {
      var word = words[wordIndex];
      if (!isDeleting && shownLength === word.length) { isDeleting = true; return window.setTimeout(step, 2200); }
      if (isDeleting && shownLength === 0) {
        isDeleting = false;
        wordIndex = (wordIndex + 1) % words.length;
        return window.setTimeout(step, 260);
      }
      shownLength += isDeleting ? -1 : 1;
      typedWord.textContent = words[wordIndex].slice(0, shownLength);
      window.setTimeout(step, isDeleting ? 45 : 85);
    }
    window.setTimeout(step, 2400);
  }

  // Feature filters.
  var filterButtons = Array.prototype.slice.call(document.querySelectorAll(".filters button"));
  var featureList = document.querySelector(".list");
  var featureCards = featureList ? Array.prototype.slice.call(featureList.querySelectorAll("article")) : [];
  filterButtons.forEach(function (button) {
    button.addEventListener("click", function () {
      var filter = button.dataset.filter;
      filterButtons.forEach(function (other) { other.setAttribute("aria-pressed", String(other === button)); });
      featureCards.forEach(function (card) { card.hidden = filter !== "all" && card.dataset.cat !== filter; });
      featureList.classList.toggle("filtered", filter !== "all");
    });
  });

  // Copy the install command.
  var copyButton = document.getElementById("copy");
  if (copyButton) {
    copyButton.addEventListener("click", function () {
      var command = "curl -fsSL https://anaylab.github.io/wisp/install.sh | bash";
      function done() { copyButton.textContent = "Copied"; window.setTimeout(function () { copyButton.textContent = "Copy"; }, 1600); }
      if (navigator.clipboard) navigator.clipboard.writeText(command).then(done, done); else done();
    });
  }
})();

// The hero replica: app-preview.js plays it on its own only on phones; on a desktop the old page
// drove it from the scroll. Here it simply plays while it's on screen, everywhere.
window.wispWhenIdle(function () {
  var host = document.querySelector("[data-app]");
  if (!host || !window.WispPreview) return;
  host.parentElement.classList.add("has-app");
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var playsOnItsOwnAlready = reduceMotion || window.matchMedia("(max-width: 900px), (pointer: coarse)").matches;
  if (playsOnItsOwnAlready) return;
  var STORY_SECONDS = 12, HOLD_SECONDS = 3;
  var isVisible = false, startedAt = 0;
  function tick(now) {
    if (!isVisible) return;
    if (!startedAt) startedAt = now;
    var seconds = ((now - startedAt) / 1000) % (STORY_SECONDS + HOLD_SECONDS);
    window.WispPreview.setProgress(Math.min(1, seconds / STORY_SECONDS));
    window.requestAnimationFrame(tick);
  }
  new IntersectionObserver(function (entries) {
    var wasVisible = isVisible;
    isVisible = entries[0].isIntersecting;
    if (isVisible && !wasVisible) window.requestAnimationFrame(tick);
  }, { threshold: 0.25 }).observe(host);
});

// Light / dark, like Kite's moon button. The choice is remembered; without one the page follows the system.
(function () {
  var root = document.documentElement;
  var toggle = document.querySelector("[data-theme-toggle]");
  if (!toggle) return;
  function label() { toggle.setAttribute("aria-label", root.dataset.theme === "dark" ? "Switch to light mode" : "Switch to dark mode"); }
  label();
  toggle.addEventListener("click", function () {
    root.dataset.theme = root.dataset.theme === "dark" ? "light" : "dark";
    try { localStorage.setItem("wisp-theme", root.dataset.theme); } catch (error) {}
    label();
  });
  var systemQuery = window.matchMedia("(prefers-color-scheme: dark)");
  var follow = function (event) {
    var saved = null;
    try { saved = localStorage.getItem("wisp-theme"); } catch (error) {}
    if (!saved) { root.dataset.theme = event.matches ? "dark" : "light"; label(); }
  };
  if (systemQuery.addEventListener) systemQuery.addEventListener("change", follow);
})();

// Privacy: switch between the default (everything on the Mac) and a cloud key (the model step leaves).
(function () {
  var panel = document.querySelector(".privacy-panel");
  if (!panel) return;
  var ROUTES = {
    local: { state: "All on-device", model: "Your model", detail: "Ollama · localhost",
      note: "Your voice, your screen and the model's answer never leave this Mac. There's no route out, so there's nothing to switch off." },
    cloud: { state: "One step leaves, labelled first", model: "Cloud model", detail: "Claude · GPT · Gemini, your key",
      note: "Only the transcript and, if needed, a screenshot go to the provider you chose, and Wisp says so first. Speech and voice still stay on your Mac." }
  };
  var buttons = Array.prototype.slice.call(panel.querySelectorAll("[data-route-choice]"));
  function show(routeName) {
    var route = ROUTES[routeName];
    panel.dataset.route = routeName;
    buttons.forEach(function (button) { button.setAttribute("aria-pressed", String(button.dataset.routeChoice === routeName)); });
    panel.querySelector("[data-route-text]").textContent = route.state;
    panel.querySelector("[data-route-model]").textContent = route.model;
    panel.querySelector("[data-route-model-detail]").textContent = route.detail;
    panel.querySelector("[data-route-note]").textContent = route.note;
  }
  buttons.forEach(function (button) { button.addEventListener("click", function () { show(button.dataset.routeChoice); }); });
})();

// Numbers count up once when they come into view.
(function () {
  var numbers = Array.prototype.slice.call(document.querySelectorAll("[data-count]"));
  if (!numbers.length || !("IntersectionObserver" in window) || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  var observer = new IntersectionObserver(function (entries) {
    entries.forEach(function (entry) {
      if (!entry.isIntersecting) return;
      observer.unobserve(entry.target);
      var element = entry.target, target = parseInt(element.dataset.count, 10), startedAt = 0;
      function tick(now) {
        if (!startedAt) startedAt = now;
        var progress = Math.min(1, (now - startedAt) / 900);
        element.textContent = String(Math.round(target * (1 - Math.pow(1 - progress, 3))));
        if (progress < 1) window.requestAnimationFrame(tick);
      }
      window.requestAnimationFrame(tick);
    });
  }, { threshold: 0.6 });
  numbers.forEach(function (element) { observer.observe(element); });
})();
