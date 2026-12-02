// Two small things, and the page is whole without either.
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

  // 2. A Copy button on the install command. A screen reader hears what it
  //    copies, and is told once it has: the word on the button changing
  //    isn't announced by itself.
  var command = document.getElementById('install-command');
  if (command && navigator.clipboard && navigator.clipboard.writeText) {
    var button = document.createElement('button');
    button.type = 'button';
    button.className = 'copy';
    button.textContent = 'Copy';
    button.setAttribute('aria-label', 'Copy the install command');
    var status = document.createElement('span');
    status.className = 'visually-hidden';
    status.setAttribute('role', 'status');
    var timer;
    button.addEventListener('click', function () {
      navigator.clipboard.writeText(command.textContent.trim()).then(function () {
        button.textContent = 'Copied';
        status.textContent = 'Install command copied.';
        clearTimeout(timer);
        timer = setTimeout(function () {
          button.textContent = 'Copy';
          status.textContent = '';
        }, 1600);
      }, function () {});
    });
    command.parentNode.appendChild(button);
    command.parentNode.appendChild(status);
  }
})();
