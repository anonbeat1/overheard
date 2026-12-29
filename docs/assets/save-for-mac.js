// Keep the normal DMG link on desktop and whenever the dialog API is missing.
(() => {
  const handheld = /Android|iPhone|iPad|iPod/i.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  const links = document.querySelectorAll('a[data-mac-download]');
  if (!handheld || !links.length || !window.HTMLDialogElement?.prototype.showModal) return;

  const url = 'https://getoverheard.dev/';
  const dialog = document.createElement('dialog');
  dialog.className = 'save-mac';
  dialog.setAttribute('aria-labelledby', 'save-title');
  dialog.innerHTML = `
    <form method="dialog"><button aria-label="Close" autofocus>×</button></form>
    <h2 id="save-title">Save for Mac</h2>
    <p>Overheard runs on Apple Silicon Macs. Send yourself the install link to open on your Mac.</p>
    <input readonly aria-label="Install link">
    <div><button type="button" class="copy-link">Copy link</button>
    <button type="button" class="share-link">Share…</button></div>
    <p role="status"></p>
    <a>Download the Mac DMG here</a>`;
  document.body.append(dialog);
  const input = dialog.querySelector('input');
  const status = dialog.querySelector('[role=status]');
  input.value = url;
  input.addEventListener('click', () => input.select());
  dialog.querySelector('a').href = links[0].href;

  dialog.querySelector('.copy-link').addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(url);
      status.textContent = 'Link copied.';
    } catch {
      input.focus();
      input.select();
      status.textContent = 'Select the link above and tap Copy.';
    }
  });
  const share = dialog.querySelector('.share-link');
  if (!navigator.share) share.remove();
  else share.addEventListener('click', async () => {
    try {
      await navigator.share({ title: 'Overheard for Mac', url });
    } catch (error) {
      if (error.name !== 'AbortError') status.textContent = 'Use Copy link to share manually.';
    }
  });

  for (const link of links) {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = link.className;
    button.textContent = 'Save for Mac';
    button.setAttribute('aria-haspopup', 'dialog');
    button.addEventListener('click', () => {
      status.textContent = '';
      dialog.showModal();
    });
    link.replaceWith(button);
  }
})();
