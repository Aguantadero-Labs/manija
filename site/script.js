// Three small things, and the page is whole without any of them.
(function () {
  'use strict';

  // 1. If a release exists, name it and point the download buttons at its zip.
  //    No release, no network, a rate limit: the page keeps what it says.
  var api = 'https://api.github.com/repos/Aguantadero-Labs/manija/releases/latest';
  if (window.fetch) {
    fetch(api, { headers: { Accept: 'application/vnd.github+json' } })
      .then(function (response) { return response.ok ? response.json() : null; })
      .then(function (release) {
        if (!release || !release.tag_name) return;
        var zip = (release.assets || []).filter(function (asset) {
          return /^Manija-.+\.zip$/.test(asset.name) && asset.browser_download_url;
        })[0];
        var version = String(release.tag_name).replace(/^v/, '');
        document.querySelectorAll('[data-release-status]').forEach(function (el) {
          el.textContent = 'Latest release: ' + version + '.';
        });
        if (!zip) return;
        document.querySelectorAll('a[data-download]').forEach(function (a) {
          a.href = zip.browser_download_url;
        });
      })
      .catch(function () {});
  }

  // 2. A Copy button on each install command. A screen reader hears what
  //    it copies, and is told once it has: the word on the button changing
  //    isn't announced by itself.
  if (navigator.clipboard && navigator.clipboard.writeText) {
    Array.prototype.forEach.call(document.querySelectorAll('pre[data-copy]'), function (command) {
      var what = command.getAttribute('data-copy');
      var button = document.createElement('button');
      button.type = 'button';
      button.className = 'copy';
      button.textContent = 'Copy';
      button.setAttribute('aria-label', 'Copy ' + what);
      var status = document.createElement('span');
      status.className = 'visually-hidden';
      status.setAttribute('role', 'status');
      var timer;
      button.addEventListener('click', function () {
        navigator.clipboard.writeText(command.textContent.trim()).then(function () {
          button.textContent = 'Copied';
          status.textContent = what.charAt(0).toUpperCase() + what.slice(1) + ' copied.';
          clearTimeout(timer);
          timer = setTimeout(function () {
            button.textContent = 'Copy';
            status.textContent = '';
          }, 1600);
        }, function () {});
      });
      command.parentNode.appendChild(button);
      command.parentNode.appendChild(status);
    });
  }

  // 3. The themes, as a carousel that goes round: a scroller over the deck
  //    is what the finger, the trackpad, a dragging mouse and the arrow keys
  //    move, and every window is placed by how far it is from the front.
  var carousel = document.querySelector('[data-carousel]');
  if (carousel) {
    var deck = carousel.querySelector('.deck');
    var slides = Array.prototype.slice.call(deck.querySelectorAll('img'));
    var name = carousel.querySelector('.carousel-name');
    var count = slides.length, copies = 3;
    var still = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var light = window.matchMedia('(prefers-color-scheme: light)');
    var motion = still ? 'auto' : 'smooth';
    var width = 0, slide = 0, pitch = 1, front = -1;
    var settle = null;

    // The scroller: a stop for every window, three times round, so it can
    // jump back to the middle round unseen whenever it comes to rest.
    var track = document.createElement('div');
    track.className = 'track';
    track.tabIndex = 0;
    track.setAttribute('aria-label', 'Themes: use the arrow keys to turn');
    var row = document.createElement('div');
    row.className = 'track-row';
    var lead = document.createElement('span'), tail = document.createElement('span');
    row.appendChild(lead);
    var stops = [];
    for (var i = 0; i < count * copies; i++) {
      var stop = document.createElement('span');
      stop.className = 'stop';
      stops.push(stop);
      row.appendChild(stop);
    }
    row.appendChild(tail);
    track.appendChild(row);
    carousel.insertBefore(track, deck.nextSibling);

    // How far from the front's center a window that far away stands, and how
    // big and how clear it is.
    var offset = function (away) {
      var a = Math.abs(away);
      var x = width * (a <= 1 ? 0.2 * a : 0.2 + 0.12 * (a - 1));
      return away < 0 ? -x : x;
    };

    var place = function () {
      var at = track.scrollLeft / pitch;
      slides.forEach(function (img, index) {
        var away = ((index - at) % count + count * 1.5) % count - count / 2;
        var a = Math.abs(away);
        if (a >= 3) { img.style.visibility = 'hidden'; return; }
        img.style.visibility = '';
        img.style.transform = 'translateX(' + offset(away).toFixed(1) + 'px) scale(' + (1 - 0.17 * a).toFixed(3) + ')';
        // Faded toward the page, not made see-through, so a window behind
        // doesn't show through the one in front; past two away it goes.
        var fade = Math.min(a, 2) / 2;
        img.style.filter = (light.matches
          ? 'contrast(' + (1 - 0.55 * fade).toFixed(3) + ') brightness(' + (1 + 0.3 * fade).toFixed(3) + ')'
          : 'brightness(' + (1 - 0.7 * fade).toFixed(3) + ')') + ' drop-shadow(var(--shadow))';
        img.style.opacity = a > 2 ? (3 - a).toFixed(3) : '';
        img.style.zIndex = String(Math.round(100 - 10 * a));
      });
      var now = ((Math.round(at) % count) + count) % count;
      if (now !== front) {
        front = now;
        name.textContent = slides[now].getAttribute('data-name');
      }
    };

    var layout = function () {
      var at = front < 0 ? count : Math.round(track.scrollLeft / pitch);
      width = carousel.clientWidth;
      // The window in front is 1072 wide wherever that leaves the ones
      // behind room to show, so a Retina display draws each of its pixels
      // as one of its own (as .shot.full); narrower, it takes a share.
      slide = width < 700 ? width * 0.8 : width >= 1300 ? 1072 : width * 0.6;
      pitch = Math.round(slide * 0.5);
      carousel.style.setProperty('--slide', slide + 'px');
      carousel.style.setProperty('--deck-height', Math.round(slide * 712 / 1072) + 'px');
      lead.style.width = tail.style.width = (width - pitch) / 2 + 'px';
      stops.forEach(function (stop) { stop.style.width = pitch + 'px'; });
      track.scrollLeft = at * pitch;
      place();
    };

    // At rest: back to the middle round, unseen.
    var rest = function () {
      if (track.classList.contains('dragging') && dragging) return;
      track.classList.remove('dragging');
      var at = Math.round(track.scrollLeft / pitch);
      if (at < count || at >= count * 2) {
        track.scrollLeft = (((at % count) + count) % count + count) * pitch;
      }
    };
    track.addEventListener('scroll', function () {
      place();
      clearTimeout(settle);
      settle = setTimeout(rest, 140);
    }, { passive: true });

    var go = function (by) {
      track.scrollBy({ left: by * pitch, behavior: motion });
    };

    // A mouse drags it, and a click on a window behind brings it to the front.
    var dragging = false, startX = 0, startScroll = 0, moved = false;
    track.addEventListener('pointerdown', function (event) {
      if (event.pointerType !== 'mouse' || event.button !== 0) return;
      dragging = true;
      moved = false;
      startX = event.clientX;
      startScroll = track.scrollLeft;
      track.setPointerCapture(event.pointerId);
      event.preventDefault();
    });
    track.addEventListener('pointermove', function (event) {
      if (!dragging) return;
      var dx = event.clientX - startX;
      if (!moved && Math.abs(dx) < 5) return;
      if (!moved) track.classList.add('dragging');
      moved = true;
      track.scrollLeft = startScroll - dx;
    });
    var drop = function (event) {
      if (!dragging) return;
      dragging = false;
      if (moved) {
        track.scrollTo({ left: Math.round(track.scrollLeft / pitch) * pitch, behavior: motion });
        return;
      }
      var box = track.getBoundingClientRect();
      var x = event.clientX - box.left - box.width / 2, best = 0;
      [-2, -1, 1, 2].forEach(function (away) {
        if (Math.abs(x - offset(away)) < Math.abs(x - offset(best))) best = away;
      });
      if (best) go(best);
    };
    track.addEventListener('pointerup', drop);
    track.addEventListener('pointercancel', drop);
    track.addEventListener('keydown', function (event) {
      var by = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
      if (!by) return;
      event.preventDefault();
      go(by);
    });
    window.addEventListener('resize', layout);
    light.addEventListener('change', place);

    carousel.classList.add('live');
    name.hidden = false;
    layout();
  }
})();
