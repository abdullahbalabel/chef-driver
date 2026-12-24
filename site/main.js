// Films play only while they are seen, and never for whoever asked for less motion. Nothing is counted or sent.
const calm = matchMedia('(prefers-reduced-motion: reduce)');
const file = p => (window.FILES && window.FILES[p]) || p; // a one-file copy of the page brings its films along
const start = v => { if (!calm.matches) { v.muted = true; const p = v.play(); if (p) p.catch(() => {}); } };
const seen = new IntersectionObserver(all => { for (const e of all) { e.target.seen = e.isIntersecting; e.isIntersecting ? start(e.target) : e.target.pause(); } }, { threshold: .25 });
document.querySelectorAll('video').forEach(v => { if (calm.matches) v.controls = true; seen.observe(v); });

let film = document.querySelector('.stage video'), title = document.querySelector('.say h3'), how = document.querySelector('.say p'), picks = [...document.querySelectorAll('.picks button')];
function show(b, move) {
  if (b.getAttribute('aria-pressed') === 'true') return;
  picks.forEach(p => p.setAttribute('aria-pressed', p === b));
  title.textContent = b.textContent; how.textContent = b.dataset.how; 
  const set = v => { v.poster = file(`hands/${b.dataset.f}.webp`); v.src = file(`hands/${b.dataset.f}.mp4`); v.setAttribute('aria-label', `${b.textContent}. ${b.dataset.how}`); };
  const seenBefore = film.seen, next = window.changeFilm ? window.changeFilm(film, set) : set(film);
  if (next) { seen.unobserve(film); film = next; film.seen = seenBefore; seen.observe(film); }
  if (film.seen) start(film);
  const row = b.parentElement; // only the row moves, not the page
  if (move && row.scrollWidth > row.clientWidth) row.scrollBy({ left: b.getBoundingClientRect().left + b.offsetWidth / 2 - innerWidth / 2, behavior: calm.matches ? 'auto' : 'smooth' });
}
picks.forEach(b => b.addEventListener('click', () => show(b, true)));

document.querySelectorAll('.copy').forEach(b => b.addEventListener('click', async () => {
  const before = b.textContent;
  try { await navigator.clipboard.writeText(b.previousElementSibling.textContent.trim()); b.textContent = b.dataset.done; } catch { getSelection().selectAllChildren(b.previousElementSibling); }
  setTimeout(() => { b.textContent = before; }, 1800);
}));
