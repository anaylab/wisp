// A soft, slowly breathing patch of light drawn as an ordered dither, the way Kastle's shader panels
// look, but in Wisp's lavender and sage. Drawn at a low resolution and scaled up with hard pixels, so
// it stays cheap: about 40k cells a frame, only while it's on screen, one still frame for reduced motion.
//
//   <canvas data-glow="arch">  a dark dome that opens to a bright, calm centre (for text on top)
//   <canvas data-glow="band">  a dark band with a glow rising from the bottom (behind a product shot)
(function () {
  var canvases = Array.prototype.slice.call(document.querySelectorAll("canvas[data-glow]"));
  if (!canvases.length) return;
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  // 4×4 Bayer matrix: the threshold each cell compares against, so tones become patterns, not mush.
  var BAYER = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map(function (value) { return (value + 0.5) / 16; });

  function hexToRgb(hex) {
    var number = parseInt(hex.replace("#", ""), 16);
    return [(number >> 16) & 255, (number >> 8) & 255, number & 255];
  }

  // Cheap smooth noise from a few drifting sine waves: plenty for a soft, organic edge.
  function waves(x, y, time) {
    return Math.sin(x * 3.1 + time * 0.7) * 0.5 + Math.sin(y * 4.3 - time * 0.5 + x * 1.7) * 0.3
      + Math.sin((x + y) * 7.9 + time * 1.1) * 0.2 + Math.sin(x * 13.0 - y * 11.0 + time * 1.6) * 0.12;
  }

  function setUp(canvas) {
    var shape = canvas.dataset.glow;
    var CELL = 4;
    var context = canvas.getContext("2d");
    var buffer = document.createElement("canvas");
    var bufferContext = buffer.getContext("2d");
    var image = null, columns = 0, rows = 0, isVisible = false, frameRequested = false, lastDrawn = 0;

    function palette() {
      var styles = getComputedStyle(canvas);
      return {
        core: hexToRgb((styles.getPropertyValue("--glow-core") || "#FCFCFC").trim()),
        dark: hexToRgb((styles.getPropertyValue("--glow-dark") || "#060608").trim()),
        mid: hexToRgb("#2B2B33"),
        lavender: hexToRgb("#9D8CFF"),
        sage: hexToRgb("#7FC4A8"),
        mist: hexToRgb("#D9D3FF")
      };
    }
    var colors = palette();

    function resize() {
      var bounds = canvas.getBoundingClientRect();
      columns = Math.max(1, Math.ceil(bounds.width / CELL));
      rows = Math.max(1, Math.ceil(bounds.height / CELL));
      buffer.width = columns; buffer.height = rows;
      image = bufferContext.createImageData(columns, rows);
      var ratio = Math.min(window.devicePixelRatio || 1, 2);
      canvas.width = Math.round(bounds.width * ratio); canvas.height = Math.round(bounds.height * ratio);
      colors = palette();
      draw(lastDrawn || 0);
    }

    // How bright a point is, 0 (dark) … 1 (the calm centre), for each shape.
    function brightness(u, v, time) {
      if (shape === "arch") {
        // Centre a little below the middle; the bright core is an ellipse with a ragged, moving edge.
        var dx = (u - 0.5) / 0.42, dy = (v - 0.6) / 0.5;
        var distance = Math.sqrt(dx * dx + dy * dy);
        var edge = 1 + waves(Math.atan2(dy, dx), distance, time) * 0.16;
        return 1 - (distance / edge - 0.62) * 1.35;
      }
      // band: a wide light behind the middle, so it spills out around whatever sits on top.
      // It tops out at lavender-mist, never the page colour, so a dark screenshot over it stays calm.
      var bx = (u - 0.5) / 0.62, by = (v - 0.72) / 0.62;
      var reach = Math.sqrt(bx * bx + by * by);
      var ripple = 1 + waves(Math.atan2(by, bx), reach, time) * 0.14;
      return Math.min(0.76, (1 - reach / ripple) * 1.3);
    }

    function draw(time) {
      if (!image) return;
      var data = image.data, index = 0;
      for (var row = 0; row < rows; row++) {
        var v = row / rows;
        for (var column = 0; column < columns; column++) {
          var u = column / columns;
          var level = brightness(u, v, time);
          var threshold = BAYER[(row & 3) * 4 + (column & 3)];
          var color;
          // Outside the dome of the arch the canvas is see-through, so the page shows.
          if (shape === "arch") {
            var ax = (u - 0.5) / 0.5, ay = (1 - v) / 1.0;
            if (ax * ax + ay * ay > 1) { data[index + 3] = 0; index += 4; continue; }
          }
          if (level > 0.78 + threshold * 0.12) color = colors.core;
          else if (level > 0.6) color = (threshold < (level - 0.6) / 0.18) ? colors.mist : colors.lavender;
          else if (level > 0.42) {
            // The rim: lavender and sage cut by diagonal hatching.
            var hatch = ((column + row) % 5) === 0;
            color = hatch ? colors.core : (threshold < (level - 0.42) / 0.18 ? colors.lavender : (((column >> 2) + (row >> 2) + Math.floor(time)) % 7 === 0 ? colors.sage : colors.mid));
          } else {
            // The dark field: mottled grey blocks that slowly drift, plus faint hatch lines.
            var mottle = waves(Math.floor(column / 3) * 0.09, Math.floor(row / 3) * 0.09, time * 0.6) * 0.5 + 0.5;
            var lineOn = ((column + row) % 6) === 0 && mottle > 0.45;
            color = (lineOn || threshold < Math.max(0, level) * 0.9 * mottle) ? colors.mid : colors.dark;
          }
          data[index] = color[0]; data[index + 1] = color[1]; data[index + 2] = color[2]; data[index + 3] = 255;
          index += 4;
        }
      }
      bufferContext.putImageData(image, 0, 0);
      context.imageSmoothingEnabled = false;
      context.clearRect(0, 0, canvas.width, canvas.height);
      context.drawImage(buffer, 0, 0, canvas.width, canvas.height);
    }

    // ~24 frames a second is plenty for something this slow, and halves the work.
    function tick(now) {
      frameRequested = false;
      if (!isVisible) return;
      if (now - lastDrawn > 40) { lastDrawn = now; draw(now / 1000 * 0.55); }
      frameRequested = true;
      window.requestAnimationFrame(tick);
    }

    resize();
    if ("ResizeObserver" in window) new ResizeObserver(resize).observe(canvas);
    // Re-read the colours when the page switches between light and dark.
    new MutationObserver(function () { colors = palette(); draw(lastDrawn / 1000 * 0.55); })
      .observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] });
    if (reduceMotion || !("IntersectionObserver" in window)) { draw(2); return; }
    new IntersectionObserver(function (entries) {
      isVisible = entries[0].isIntersecting;
      if (isVisible && !frameRequested) { frameRequested = true; window.requestAnimationFrame(tick); }
    }).observe(canvas);
  }

  canvases.forEach(setUp);
})();
