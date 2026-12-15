// The page's finer motion: headlines that arrive word by word, groups whose items follow each other
// in, a soft light that follows the pointer over panels, the install command typing itself, and the
// hero screenshot easing up as you scroll. Everything here stands still for reduced motion.
(function () {
  var root = document.documentElement;
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (reduceMotion) root.classList.add("still");

  function onceVisible(elements, callback, rootMargin) {
    if (!("IntersectionObserver" in window) || reduceMotion) { elements.forEach(callback); return; }
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        observer.unobserve(entry.target);
        callback(entry.target);
      });
    }, { rootMargin: rootMargin || "0px 0px -10% 0px" });
    elements.forEach(function (element) { observer.observe(element); });
  }

  // Headlines: each word rises out of its own line, one after another. The words stay real text, with
  // the spaces between them, so they read and copy as before.
  function splitWords(element) {
    var index = 0;
    Array.prototype.slice.call(element.childNodes).forEach(function (node) {
      // Gradient words are split too, carrying the running word count so they arrive in order.
      if (node.nodeType === 1 && node.classList.contains("grad")) { index = splitInside(node, index); return; }
      if (node.nodeType !== 3) return;
      var fragment = document.createDocumentFragment();
      node.textContent.split(/(\s+)/).forEach(function (part) {
        if (!part) return;
        if (/^\s+$/.test(part)) { fragment.appendChild(document.createTextNode(part)); return; }
        var outer = document.createElement("span"); outer.className = "w";
        var inner = document.createElement("span"); inner.textContent = part;
        inner.style.setProperty("--wi", String(index++));
        outer.appendChild(inner); fragment.appendChild(outer);
      });
      element.replaceChild(fragment, node);
    });
    element.classList.add("words");
    return index;
  }
  function splitInside(element, startIndex) {
    var index = startIndex;
    Array.prototype.slice.call(element.childNodes).forEach(function (node) {
      if (node.nodeType !== 3) return;
      var fragment = document.createDocumentFragment();
      node.textContent.split(/(\s+)/).forEach(function (part) {
        if (!part) return;
        if (/^\s+$/.test(part)) { fragment.appendChild(document.createTextNode(part)); return; }
        var outer = document.createElement("span"); outer.className = "w";
        var inner = document.createElement("span"); inner.textContent = part;
        inner.style.setProperty("--wi", String(index++));
        outer.appendChild(inner); fragment.appendChild(outer);
      });
      element.replaceChild(fragment, node);
    });
    return index;
  }
  var headlines = Array.prototype.slice.call(document.querySelectorAll(".hero h1, .chapter-head h2, .arch-copy h2, .get h2, .faq h2"));
  headlines.forEach(splitWords);
  onceVisible(headlines, function (element) { element.classList.add("words-in"); });

  // Groups: their children come in one after another (capped, so long lists don't drag).
  var groups = Array.prototype.slice.call(document.querySelectorAll("[data-stagger]"));
  groups.forEach(function (group) {
    Array.prototype.slice.call(group.children).forEach(function (child, index) { child.style.setProperty("--i", String(Math.min(index, 11))); });
  });
  onceVisible(groups, function (group) { group.classList.add("staggered"); });

  // A soft light that follows the pointer over panels.
  if (!reduceMotion && window.matchMedia("(pointer: fine)").matches) {
    Array.prototype.slice.call(document.querySelectorAll(".spot")).forEach(function (panel) {
      panel.addEventListener("pointermove", function (event) {
        var bounds = panel.getBoundingClientRect();
        panel.style.setProperty("--mx", (event.clientX - bounds.left) + "px");
        panel.style.setProperty("--my", (event.clientY - bounds.top) + "px");
      });
    });
  }

  // The install command types itself the first time it's seen.
  var typeLine = document.querySelector("[data-type-line]");
  if (typeLine && !reduceMotion) {
    var command = typeLine.textContent;
    typeLine.textContent = "";
    typeLine.classList.add("typing");
    onceVisible([typeLine], function () {
      var shown = 0;
      (function typeNext() {
        shown += 1;
        typeLine.textContent = command.slice(0, shown);
        if (shown < command.length) window.setTimeout(typeNext, 18 + Math.random() * 34);
        else window.setTimeout(function () { typeLine.classList.remove("typing"); }, 1800);
      })();
    }, "0px 0px -20% 0px");
  }

  // The hero screenshot eases up a little as the page scrolls, so it feels like it lifts into view.
  var heroShot = document.querySelector(".hero-shot .shot");
  if (heroShot && !reduceMotion) {
    var ticking = false;
    function lift() {
      ticking = false;
      var progress = Math.max(0, Math.min(1, window.scrollY / 700));
      heroShot.style.transform = "translateY(" + (28 - progress * 28).toFixed(1) + "px) scale(" + (0.965 + progress * 0.035).toFixed(4) + ")";
    }
    window.addEventListener("scroll", function () { if (!ticking) { ticking = true; window.requestAnimationFrame(lift); } }, { passive: true });
    lift();
  }

  // The steps' progress bar only runs while the steps are moving on by themselves.
  var steps = document.querySelector("[data-steps]");
  if (steps) {
    steps.addEventListener("mouseenter", function () { steps.dataset.auto = "off"; });
    steps.addEventListener("mouseleave", function () { steps.dataset.auto = "on"; });
    steps.dataset.auto = reduceMotion ? "off" : "on";
  }
})();
