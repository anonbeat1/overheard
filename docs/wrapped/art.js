// The Mac and web artwork use the same 600-unit canvas and time in seconds.
(() => {
  const tau = Math.PI * 2;
  const { sin, cos, abs } = Math;
  const peach = '#ffae5c',
    pink = '#ff5472',
    violet = '#a673ff';
  function paint(c, kind, t, stats) {
    const phase = (t * tau) / 36;
    const gradient = (x, y, u, v, ...colors) => {
      const g = c.createLinearGradient(x, y, u, v);
      colors.forEach((s, i) => g.addColorStop(i / (colors.length - 1), s));
      return g;
    };
    function ellipse(x, y, rx, ry, fill, stroke, width = 1) {
      c.beginPath();
      c.ellipse(x, y, rx, ry, 0, 0, tau);
      if (fill) {
        c.fillStyle = fill;
        c.fill();
      }
      if (stroke) {
        c.strokeStyle = stroke;
        c.lineWidth = width;
        c.stroke();
      }
    }
    const dot = (x, y, r, color) => ellipse(x, y, r, r, color);
    function rect(x, y, w, h, r, fill) {
      c.beginPath();
      c.roundRect(x, y, w, h, r);
      c.fillStyle = fill;
      c.fill();
    }
    function text(s, x, y, size, color) {
      c.fillStyle = color;
      c.font = '700 ' + size + 'px Geist, sans-serif';
      c.textAlign = 'center';
      c.fillText(s, x, y);
    }
    c.save();
    c.translate(300, 300);
    if (kind === 'movie') {
      // Projector light, two independent reels and a moving strip of film.
      c.beginPath();
      c.moveTo(81, 22);
      c.lineTo(299, -123);
      c.lineTo(299, 218);
      c.lineTo(81, 75);
      c.fillStyle = gradient(81, 0, 300, 0, '#ffecbe', '#ffab5755', '#ff935000');
      c.fill();
      c.globalAlpha = 0.82 + 0.17 * sin(27 * t);
      for (let j = 0; j < 90; j++) {
        const d = (j * 31 + t * 30) % 210;
        dot(85 + d, 50 + sin(73 * j + t) * d * 0.68, 1 + (j % 3) * 0.45, '#ffdfa1');
      }
      c.globalAlpha = 1;
      rect(-125, 122, 28, 95, 10, peach);
      rect(-207, 204, 192, 21, 10, peach);
      rect(15, 9, 83, 81, 12, peach);
      rect(88, -4, 23, 107, 9, '#fff0c3');
      rect(-243, -46, 276, 196, 33, gradient(0, -46, 0, 150, '#ffb676', '#f04663', '#6e1947'));
      for (let j = 0; j < 6; j++) rect(-212 + j * 16, 60, 8, 46, 4, '#39122f');
      dot(-35, 52, 17, '#ffe9b2');
      for (const [x, y, r] of [
        [-171, -118, 109],
        [24, -98, 83],
      ]) {
        c.save();
        c.translate(x, y);
        c.rotate(t * 1.25);
        dot(0, 0, r, gradient(-r, -r, r, r, '#ffd9a1', '#ff824d', '#b92855'));
        ellipse(0, 0, r - 9, r - 9, null, '#41172a', 4);
        for (let i = 0; i < 6; i++) {
          c.rotate(tau / 6);
          dot(0, r * 0.56, r * 0.212, '#1c0c16');
        }
        dot(0, 0, 13, '#260d24');
        c.restore();
      }
    } else if (kind === 'nap') {
      for (let i = 0; i < 110; i++) {
        const x = sin(i * 7654) * 274,
          y = sin(i * 194) * 260;
        c.globalAlpha = 0.5 + 0.46 * sin(i + t * 2);
        dot(x, y, 1 + (i % 4) * 0.59, '#e5dbff');
        if (i % 9 === 0) {
          rect(x - 9, y - 1, 18, 2, 1, 'white');
          rect(x - 1, y - 9, 2, 18, 1, 'white');
        }
      }
      c.globalAlpha = 1;
      c.translate(-7, 10 * sin(t));
      c.shadowColor = violet;
      c.shadowBlur = 22;
      c.beginPath();
      c.arc(0, 0, 184, -Math.PI * 0.5, Math.PI * 0.25, true);
      c.quadraticCurveTo(-144, 118, 0, -184);
      c.fillStyle = gradient(0, -190, -90, 182, '#fff2dc', '#c7adff', '#7260ff');
      c.fill();
      c.shadowBlur = 0;
      for (let i = 0; i < 3; i++)
        text('z', 60 + i * 51, -8 - i * 49 + sin(t * 2 + i) * 6, 43 + i * 19, '#ded4ff');
    } else if (kind === 'song') {
      c.save();
      c.rotate(-0.27);
      c.scale(1, 0.86);
      dot(0, 14, 254, '#381437');
      dot(0, 0, 254, gradient(-165, -215, 175, 215, '#482150', '#090715', '#30192c', '#100912'));
      for (let r = 106; r < 253; r += 4) ellipse(0, 0, r, r, null, '#ff96cd40', 1.25);
      c.save();
      c.rotate(t * 1.55);
      for (let j = 0; j < 2; j++) {
        c.rotate(Math.PI);
        for (let i = -35; i <= 35; i++) {
          c.beginPath();
          c.arc(0, 0, 179, i * 0.009, i * 0.009 + 0.0095);
          c.lineWidth = 145;
          c.strokeStyle = 'rgba(255,196,224,' + 0.34 * (1 - abs(i) / 35) ** 2 + ')';
          c.stroke();
        }
      }
      dot(0, 0, 101, gradient(-70, -70, 70, 70, peach, pink, '#ca2da0'));
      text('SIDE A', 0, -44, 23, '#230c26');
      dot(0, 0, 12, '#100814');
      c.restore();
      c.restore();
      c.translate(226, -196);
      c.rotate(0.27);
      rect(-9, 0, 18, 194, 8, '#ffcedb');
      dot(0, 0, 33, '#f872b8');
      c.translate(0, 183);
      c.rotate(0.54);
      rect(-9, 0, 18, 82, 6, '#ffcedb');
      rect(-19, 56, 38, 70, 8, pink);
    } else if (kind === 'calendar' && stats.busiestDay) {
      const values = stats.weekdays,
        peak = Math.max(...values);
      values.forEach((n, i) => {
        const h = Math.max(5, (n / peak) * 303),
          x = -239 + i * 80;
        rect(
          x - 26,
          141 - h,
          52,
          h,
          26,
          gradient(0, 141 - h, 0, 141, ...(n === peak ? [peach, pink] : [violet, '#472e75'])),
        );
        text(n, x, 118 - h, 25, 'white');
        text('SMTWTFS'[i], x, 189, 25, '#d7c6ea');
      });
    } else if (kind === 'clock') {
      c.rotate(-0.42);
      for (let i = 0; i < 180; i++) {
        c.rotate(tau / 180);
        const a = (i * tau) / 180;
        const h =
          i % 15 === 0 ? 103 : 12 + 73 * (0.5 + 0.25 * sin(5 * a + phase) + 0.25 * cos(9 * a - phase));
        rect(-2.6, -165 - h, 5.2, h, 2.6, i % 15 === 0 ? 'white' : peach);
      }
      for (const [a, h] of [
        [0.8 + phase * 0.12, 118],
        [-0.8 + phase, 156],
      ]) {
        c.save();
        c.rotate(a);
        rect(-7, -h, 14, h + 7, 7, 'white');
        c.restore();
      }
      dot(0, 0, 17, pink);
    } else {
      const glass = kind === 'call',
        count = glass ? 100 : 168;
      c.rotate(glass ? 0.26 : -0.42);
      if (glass)
        for (let i = 0; i < 54; i++) {
          const f = (i / 54 + phase * 3) % 1;
          dot(sin(i * 91) * (2 + 32 * f * f), 198 * f * f, 2.5, peach);
        }
      for (let i = 0; i < count; i++) {
        const f = i / (count - 1),
          a = tau * f,
          bend = sin(3 * a + phase),
          r = 175 + 18 * bend;
        const w = glass ? 17 + 162 * abs(2 * f - 1) ** 0.83 : 69 + 37 * sin(2 * a + phase) + 10 * bend;
        c.save();
        if (glass) {
          c.translate(0, 470 * (f - 0.5));
          c.scale(1, 0.27);
        } else {
          c.translate(r * cos(a), 0.87 * r * sin(a) + 24 * cos(2 * a + phase));
          c.rotate(a + 0.44 * bend);
          c.scale(1, 0.34 + 0.38 * abs(sin(a + phase)));
        }
        const hue = 360 * (glass ? 0.78 + 0.17 * f : 0.83 + 0.13 * (1 + cos(a + phase)));
        const color = 'hsla(' + hue + ',100%,66%,';
        ellipse(
          0,
          0,
          w,
          w,
          glass ? '#00000013' : '#00000036',
          gradient(-w, -w, w, w, '#fff', color + '1)', color + '.23)'),
          1.85,
        );
        c.restore();
      }
    }
    c.restore();
  }

  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  function animate(canvas, kind, stats) {
    let frame,
      last = -100,
      visible = false;
    const c = canvas.getContext('2d');
    function tick(now) {
      if (!visible) return;
      if (now - last > 40) {
        last = now;
        const size = Math.min(1450, Math.ceil(canvas.clientWidth * devicePixelRatio));
        if (size && canvas.width !== size) canvas.width = canvas.height = size;
        c.setTransform(canvas.width / 600, 0, 0, canvas.height / 600, 0, 0);
        c.clearRect(0, 0, 600, 600);
        paint(c, kind, reduced.matches ? 0 : now / 1000, stats);
      }
      if (!reduced.matches && kind !== 'calendar') frame = requestAnimationFrame(tick);
    }
    const redraw = () => {
      cancelAnimationFrame(frame);
      last = -100;
      tick(performance.now());
    };
    const io = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      redraw();
    });
    const ro = new ResizeObserver(redraw);
    io.observe(canvas);
    ro.observe(canvas);
    reduced.addEventListener('change', redraw);
    return () => {
      visible = false;
      cancelAnimationFrame(frame);
      io.disconnect();
      ro.disconnect();
      reduced.removeEventListener('change', redraw);
    };
  }
  window.wrappedArt = { paint, animate };
  animate(document.querySelector('.hero'), 'cover');
})();
