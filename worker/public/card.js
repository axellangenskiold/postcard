// Flip on tap, swipe photos, arrive face-down then turn over (§4.5).
const card = document.getElementById('card');
const photos = document.getElementById('photos');
const flip = () => card.classList.toggle('flipped');

card.addEventListener('click', (e) => {
  if (e.target.closest('.nav')) return;
  flip();
});
card.addEventListener('keydown', (e) => {
  if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); flip(); }
  if (photos && (e.key === 'ArrowRight' || e.key === 'ArrowLeft')) photos.scrollBy({ left: (e.key === 'ArrowRight' ? 1 : -1) * photos.clientWidth, behavior: 'smooth' });
});
card.querySelectorAll('.nav').forEach((b) =>
  b.addEventListener('click', () => photos.scrollBy({ left: (b.classList.contains('next') ? 1 : -1) * photos.clientWidth, behavior: 'smooth' })));

const dots = card.querySelectorAll('.dots i');
photos?.addEventListener('scroll', () => {
  const i = Math.round(photos.scrollLeft / photos.clientWidth);
  dots.forEach((d, j) => d.classList.toggle('on', i === j));
}, { passive: true });

const first = photos?.querySelector('img');
const turnOver = () => setTimeout(() => card.classList.remove('flipped'), 700);
if (!first || first.complete) turnOver(); else { first.addEventListener('load', turnOver); first.addEventListener('error', turnOver); }
