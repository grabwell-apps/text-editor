// Word Frequency: a count of every word, in a new document.
app.addCommand('Count Words', () => {
  const ed = app.editor;
  const text = ed.selectedText.length > 0 ? ed.selectedText : ed.text;
  const counts = new Map();
  for (const m of text.matchAll(/[\p{L}\p{N}_'’-]+/gu)) {
    const w = m[0].toLowerCase().replace(/^['’-]+|['’-]+$/g, '');
    if (w) counts.set(w, (counts.get(w) || 0) + 1);
  }
  if (counts.size === 0) { app.message('There are no words to count.'); return; }
  const rows = [...counts.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]));
  const width = String(rows[0][1]).length;
  const lines = rows.map(([w, n]) => String(n).padStart(width) + '  ' + w);
  const total = rows.reduce((s, r) => s + r[1], 0);
  app.newDocument('Words in ' + ed.fileName + ': ' + total + ' (' + rows.length + ' different)\n\n' + lines.join('\n') + '\n');
});
