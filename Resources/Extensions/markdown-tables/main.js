// Markdown Table Formatter: pads the cells of pipe tables so the columns line up.
const isRow = (line) => /^\s*\|.*\|\s*$/.test(line);
const isRule = (cells) => cells.length > 0 && cells.every((c) => /^:?-+:?$/.test(c.trim()));

function cellsOf(line) {
  const inner = line.trim().replace(/^\|/, '').replace(/\|$/, '');
  const cells = [];
  let cur = '';
  for (let i = 0; i < inner.length; i++) {
    if (inner[i] === '\\' && i + 1 < inner.length) { cur += inner[i] + inner[i + 1]; i++; continue; }
    if (inner[i] === '|') { cells.push(cur.trim()); cur = ''; continue; }
    cur += inner[i];
  }
  cells.push(cur.trim());
  return cells;
}

function formatTable(lines) {
  const rows = lines.map(cellsOf);
  const cols = Math.max(...rows.map((r) => r.length));
  const ruleIndex = rows.findIndex(isRule);
  const align = [];
  for (let c = 0; c < cols; c++) {
    const r = ruleIndex >= 0 ? (rows[ruleIndex][c] || '').trim() : '';
    align.push(r.startsWith(':') && r.endsWith(':') ? 'center' : r.endsWith(':') ? 'right' : r.startsWith(':') ? 'left' : 'none');
  }
  const width = [];
  for (let c = 0; c < cols; c++) {
    width.push(Math.max(3, ...rows.map((r, i) => (i === ruleIndex ? 3 : [...(r[c] || '')].length))));
  }
  return rows.map((r, i) => {
    const cells = [];
    for (let c = 0; c < cols; c++) {
      const w = width[c];
      if (i === ruleIndex) {
        const a = align[c];
        const dashes = '-'.repeat(w - (a === 'center' ? 2 : a === 'none' ? 0 : 1));
        cells.push(a === 'center' ? ':' + dashes + ':' : a === 'right' ? dashes + ':' : a === 'left' ? ':' + dashes : dashes);
        continue;
      }
      const t = r[c] || '';
      const pad = w - [...t].length;
      if (align[c] === 'right') cells.push(' '.repeat(pad) + t);
      else if (align[c] === 'center') cells.push(' '.repeat(Math.floor(pad / 2)) + t + ' '.repeat(Math.ceil(pad / 2)));
      else cells.push(t + ' '.repeat(pad));
    }
    return '| ' + cells.join(' | ') + ' |';
  });
}

app.addCommand('Format Table', () => {
  const ed = app.editor;
  const lines = ed.text.split('\n');
  let first, last;
  if (ed.selectedText.length > 0) {
    const before = ed.text.slice(0, ed.selectionStart).split('\n').length - 1;
    const after = ed.text.slice(0, ed.selectionEnd).split('\n').length - 1;
    first = before; last = after;
  } else {
    const caret = ed.currentLine - 1;
    if (!isRow(lines[caret] || '')) { app.message('Put the caret in a Markdown table (lines that start and end with |).'); return; }
    first = caret; last = caret;
    while (first > 0 && isRow(lines[first - 1])) first--;
    while (last < lines.length - 1 && isRow(lines[last + 1])) last++;
  }
  let changed = 0;
  for (let i = first; i <= last;) {
    if (!isRow(lines[i])) { i++; continue; }
    let j = i;
    while (j + 1 <= last && isRow(lines[j + 1])) j++;
    const out = formatTable(lines.slice(i, j + 1));
    lines.splice(i, j - i + 1, ...out);
    changed++;
    i = j + 1;
  }
  if (changed === 0) { app.message('There is no Markdown table in the selection.'); return; }
  const start = lines.slice(0, first).join('\n').length + (first > 0 ? 1 : 0);
  ed.text = lines.join('\n');
  ed.select(start, start);
}, { key: 'cmd+alt+t' });
