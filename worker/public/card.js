// Tap a photo to see it big and swipe through them; "Turn it over" (or the paper's edge) flips the card.
// The card arrives face-down, then turns over once the first photo is in (§4.5).
const card = document.getElementById('card');
const viewer = document.getElementById('viewer');
const strip = document.getElementById('strip');
const count = document.getElementById('count');
const turn = document.getElementById('turn');
const flip = () => {
  const back = card.classList.toggle('flipped');
  turn.textContent = back ? 'See the photos' : 'Turn it over';
};

const open = (i) => {
  viewer.showModal();
  strip.scrollTo({ left: i * strip.clientWidth, behavior: 'instant' });
};
const go = (d) => strip.scrollBy({ left: d * strip.clientWidth, behavior: 'smooth' });

card.addEventListener('click', (e) => {
  const img = e.target.closest('img[data-i]');
  if (img && !card.classList.contains('flipped')) open(+img.dataset.i);
  else flip();
});
card.addEventListener('keydown', (e) => {
  const img = e.target.closest('img[data-i]');
  if (img && (e.key === 'Enter' || e.key === ' ')) { e.preventDefault(); open(+img.dataset.i); }
});
turn.addEventListener('click', flip);

viewer.querySelector('.close').addEventListener('click', () => viewer.close());
viewer.querySelector('.prev')?.addEventListener('click', () => go(-1));
viewer.querySelector('.next')?.addEventListener('click', () => go(1));
viewer.addEventListener('keydown', (e) => {
  if (e.key === 'ArrowRight') go(1);
  if (e.key === 'ArrowLeft') go(-1);
});
// Drag down to close, like the app.
let startY = null;
strip.addEventListener('touchstart', (e) => { startY = e.touches.length === 1 ? e.touches[0].clientY : null; }, { passive: true });
strip.addEventListener('touchmove', (e) => {
  const dy = startY === null ? 0 : Math.max(0, e.touches[0].clientY - startY);
  strip.style.transform = dy ? `translateY(${dy}px)` : '';
  viewer.style.opacity = dy ? String(1 - Math.min(dy / 600, 0.5)) : '';
}, { passive: true });
strip.addEventListener('touchend', (e) => {
  const dy = startY === null ? 0 : e.changedTouches[0].clientY - startY;
  strip.style.transform = viewer.style.opacity = '';
  startY = null;
  if (dy > 120) viewer.close();
});
strip.addEventListener('scroll', () => {
  if (count) count.textContent = `${Math.round(strip.scrollLeft / strip.clientWidth) + 1} / ${strip.children.length}`;
}, { passive: true });

const first = card.querySelector('.collage img');
const arrive = () => setTimeout(flip, 700);
if (!first || first.complete) arrive(); else { first.addEventListener('load', arrive); first.addEventListener('error', arrive); }
