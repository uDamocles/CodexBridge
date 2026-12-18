const query = new URLSearchParams(location.search);
document.documentElement.dataset.theme = query.get('theme') === 'dark' ? 'dark' : 'light';
for (const link of document.querySelectorAll('.repo-bar nav a')) {
  const target = new URL(link.href);
  if (query.has('theme')) target.searchParams.set('theme', query.get('theme'));
  link.href = target.href;
}
