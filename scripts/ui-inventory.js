// UI inventory for the visible-change reconciliation (core/verification.md「两种比较」).
//
// Evaluate this file's contents in the page (a browser tool's JavaScript runner,
// or Playwright's page.evaluate) and save the returned JSON string as the before /
// after evidence file. Optional: set window.__uiInventoryRoot to a CSS selector
// first to limit the capture to one region; the default is the whole page.
//
// It lists what a user can see and operate, with states, in a form two captures
// can be compared by `ui-inventory-diff.py`:
//   tables   — each table's column headers (in order)
//   controls — every visible interactive element: role, accessible name, the
//              column header it sits under (tables: first data row only, so N
//              repeated rows do not multiply the controls), and its states
// Close tours, toasts and other overlays before capturing, in both captures alike:
// their buttons are captured too.
// Deterministic for the same page and data. Colors and layout are not captured:
// design values are checked separately (computed style), see verification.md.
(() => {
  const root = (window.__uiInventoryRoot && document.querySelector(window.__uiInventoryRoot)) || document.body;
  const clean = (s) => (s || '').replace(/\s+/g, ' ').trim().slice(0, 80);
  const visible = (el) => {
    const r = el.getBoundingClientRect();
    const st = getComputedStyle(el);
    return r.width > 0 && r.height > 0 && st.visibility !== 'hidden' && st.display !== 'none';
  };
  const nameOf = (el) => {
    const by = el.getAttribute('aria-labelledby');
    if (by) return clean(by.split(/\s+/).map((id) => document.getElementById(id)?.innerText || '').join(' '));
    if (el.getAttribute('aria-label')) return clean(el.getAttribute('aria-label'));
    if (el.id) {
      const lab = root.ownerDocument.querySelector(`label[for="${CSS.escape(el.id)}"]`);
      if (lab) return clean(lab.innerText);
    }
    if (el.closest('label')) return clean(el.closest('label').innerText);
    // Never the current value: values change with data, names should not.
    return clean(el.getAttribute('title') || el.getAttribute('placeholder') || el.innerText);
  };
  const roleOf = (el) => {
    const r = el.getAttribute('role');
    if (r) return r;
    const t = el.tagName.toLowerCase();
    if (t === 'a') return 'link';
    if (t === 'select') return 'combobox';
    if (t === 'textarea') return 'textbox';
    if (t === 'input') {
      const ty = (el.type || 'text').toLowerCase();
      return { checkbox: 'checkbox', radio: 'radio', number: 'spinbutton', button: 'button', submit: 'button' }[ty] || 'textbox';
    }
    return t === 'button' ? 'button' : t;
  };
  const states = (el) => {
    const s = [];
    if (el.disabled || el.getAttribute('aria-disabled') === 'true') s.push('disabled');
    if (el.readOnly) s.push('readonly');
    const ch = el.getAttribute('aria-checked') ?? (el.type === 'checkbox' || el.type === 'radio' ? String(el.checked) : null);
    if (ch !== null) s.push('checked=' + ch);
    if (el.getAttribute('aria-selected') === 'true') s.push('selected');
    if (el.getAttribute('aria-expanded')) s.push('expanded=' + el.getAttribute('aria-expanded'));
    return s;
  };
  const tables = [];
  const skip = new Set();
  root.querySelectorAll('table').forEach((t) => {
    if (!visible(t)) return;
    const heads = [...t.querySelectorAll('thead th')].map((th) => clean(th.innerText)).filter(Boolean);
    if (!heads.length) return;
    tables.push({ headers: heads });
    const rows = [...t.querySelectorAll('tbody tr')].filter((tr) => tr.querySelector('td') && visible(tr));
    rows.slice(1).forEach((tr) => tr.querySelectorAll('*').forEach((n) => skip.add(n)));
  });
  const SEL = 'a[href],button,input:not([type=hidden]),select,textarea,[role=button],[role=switch],[role=checkbox],[role=radio],[role=tab],[role=combobox],[role=menuitem],[role=link],[role=spinbutton]';
  const controls = [];
  root.querySelectorAll(SEL).forEach((el) => {
    if (skip.has(el) || !visible(el)) return;
    if (el.parentElement && el.parentElement.closest(SEL) && roleOf(el) !== 'switch') return;
    let column = '';
    const td = el.closest('td');
    if (td) {
      const table = td.closest('table');
      const ths = [...table.querySelectorAll('thead th')];
      column = clean(ths[td.cellIndex]?.innerText || '');
    }
    controls.push({ role: roleOf(el), name: nameOf(el), column, states: states(el) });
  });
  return JSON.stringify({ kind: 'ui-inventory/1', url: location.pathname, tables, controls }, null, 1);
})()
