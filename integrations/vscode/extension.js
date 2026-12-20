'use strict';
const vscode = require('vscode');
const net = require('net');
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');

const ORDNER = path.join(os.homedir(), 'Library', 'Application Support', 'Honeyguide');
const SOCKEL = path.join(ORDNER, 'bruecke.sock');
const SCHLUESSEL = path.join(ORDNER, 'bruecke-schluessel');
const FENSTER = crypto.randomUUID();
const MAX_AUSGABE = 20000;
const MAX_ZEILEN = 20000;
const MAX_ZEILENLAENGE = 300;

let verbindung = null;
let puffer = '';
let wiederholung = null;
let beendet = false;
let markierung = null;
const befehle = [];
const laufend = new Map();

function activate(context) {
  markierung = vscode.window.createTextEditorDecorationType({
    backgroundColor: 'rgba(255, 159, 10, 0.30)',
    borderRadius: '3px',
    gutterIconPath: context.asAbsolutePath('markierung.svg'),
    gutterIconSize: 'contain',
    overviewRulerColor: 'rgba(255, 159, 10, 0.95)',
    overviewRulerLane: vscode.OverviewRulerLane.Right,
    rangeBehavior: vscode.DecorationRangeBehavior.ClosedClosed,
  });
  context.subscriptions.push(markierung);

  context.subscriptions.push(vscode.window.onDidStartTerminalShellExecution(e => mitlesen(e)));
  context.subscriptions.push(vscode.window.onDidEndTerminalShellExecution(e => {
    const eintrag = laufend.get(e.execution);
    if (!eintrag) return;
    eintrag.exitCode = e.exitCode === undefined ? null : e.exitCode;
    eintrag.fertig = true;
    laufend.delete(e.execution);
  }));
  context.subscriptions.push(vscode.window.onDidChangeWindowState(zustand => {
    melden({ art: 'zustand', fokus: zustand.focused, ordner: vscode.workspace.name || null });
  }));
  context.subscriptions.push({
    dispose: () => {
      beendet = true;
      clearTimeout(wiederholung);
      if (verbindung) verbindung.destroy();
    },
  });
  verbinden();
}

function deactivate() {}

async function mitlesen(e) {
  const eintrag = {
    befehl: (e.execution.commandLine && e.execution.commandLine.value) || '',
    ordner: e.execution.cwd ? e.execution.cwd.fsPath : null,
    terminal: e.terminal.name,
    exitCode: null,
    fertig: false,
    ausgabe: '',
  };
  befehle.push(eintrag);
  if (befehle.length > 5) befehle.shift();
  laufend.set(e.execution, eintrag);
  try {
    for await (const stueck of e.execution.read()) {
      eintrag.ausgabe = (eintrag.ausgabe + stueck).slice(-MAX_AUSGABE);
    }
  } catch (_) {
  }
}

function verbinden() {
  if (beendet) return;
  let schluessel;
  try {
    schluessel = fs.readFileSync(SCHLUESSEL, 'utf8').trim();
  } catch (_) {
    return spaeter();
  }
  const v = net.createConnection(SOCKEL);
  v.setEncoding('utf8');
  v.on('connect', () => {
    verbindung = v;
    puffer = '';
    melden({
      art: 'hallo', schluessel, fenster: FENSTER, version: '0.1.8',
      ordner: vscode.workspace.name || null, fokus: vscode.window.state.focused,
    });
  });
  v.on('data', daten => {
    puffer += daten;
    let ende;
    while ((ende = puffer.indexOf('\n')) >= 0) {
      const zeile = puffer.slice(0, ende);
      puffer = puffer.slice(ende + 1);
      if (zeile.trim()) bearbeiten(zeile);
    }
  });
  v.on('error', () => {});
  v.on('close', () => {
    if (verbindung === v) verbindung = null;
    spaeter();
  });
}

function spaeter() {
  if (beendet) return;
  clearTimeout(wiederholung);
  wiederholung = setTimeout(verbinden, 3000);
}

function melden(nachricht) {
  if (verbindung) verbindung.write(JSON.stringify(nachricht) + '\n');
}

async function bearbeiten(zeile) {
  let auftrag;
  try {
    auftrag = JSON.parse(zeile);
  } catch (_) {
    return;
  }
  let antwort;
  try {
    if (auftrag.art === 'lesen') antwort = { ok: true, lage: lesen() };
    else if (auftrag.art === 'markieren') antwort = await markieren(auftrag);
    else if (auftrag.art === 'zeigen') antwort = await zeigen(auftrag);
    else if (auftrag.art === 'stift') antwort = stift(auftrag);
    else if (auftrag.art === 'stiftweg') antwort = stiftWeg();
    else if (auftrag.art === 'entmarkieren') antwort = entmarkieren();
    else antwort = { ok: false, fehler: 'unbekannter Auftrag' };
  } catch (fehler) {
    antwort = { ok: false, fehler: String(fehler) };
  }
  if (auftrag.id !== undefined) melden({ id: auftrag.id, ...antwort });
}

function lesen() {
  const lage = {
    ordner: vscode.workspace.name || null,
    datei: null,
    probleme: [],
    terminal: befehle.slice(-3).map(b => ({
      befehl: b.befehl, ordner: b.ordner, terminal: b.terminal, exitCode: b.exitCode, fertig: b.fertig,
      ausgabe: aufraeumen(b.ausgabe).slice(-4000),
    })),
    offeneDateien: vscode.window.tabGroups.all.flatMap(g => g.tabs.map(t => t.label)).slice(0, 20),
  };
  const editor = vscode.window.activeTextEditor;
  if (!editor) return lage;
  const doc = editor.document;
  const sichtbar = editor.visibleRanges.map(r => [r.start.line + 1, r.end.line + 1]);
  let von = 1;
  let bis = doc.lineCount;
  if (doc.lineCount > MAX_ZEILEN) {
    const mitte = sichtbar.length
      ? Math.round((sichtbar[0][0] + sichtbar[sichtbar.length - 1][1]) / 2)
      : editor.selection.active.line + 1;
    bis = Math.min(doc.lineCount, Math.max(MAX_ZEILEN, mitte + MAX_ZEILEN / 2));
    von = bis - MAX_ZEILEN + 1;
  }
  const zeilen = [];
  for (let nr = von; nr <= bis; nr++) zeilen.push({ nr, text: gekuerzt(doc.lineAt(nr - 1).text) });
  const auswahl = editor.selection;
  lage.datei = {
    pfad: doc.uri.fsPath,
    name: path.basename(doc.fileName),
    relativ: vscode.workspace.asRelativePath(doc.uri),
    sprache: doc.languageId,
    zeilenzahl: doc.lineCount,
    ungespeichert: doc.isDirty,
    sichtbar,
    auswahl: auswahl.isEmpty ? null : {
      von: auswahl.start.line + 1, bis: auswahl.end.line + 1, text: doc.getText(auswahl).slice(0, 2000),
    },
    cursor: auswahl.active.line + 1,
    zeilen,
    tabs: typeof editor.options.tabSize === 'number' ? editor.options.tabSize : 4,
  };
  const schweren = ['Fehler', 'Warnung', 'Info', 'Hinweis'];
  lage.probleme = vscode.languages.getDiagnostics(doc.uri).slice(0, 30).map(d => ({
    zeile: d.range.start.line + 1,
    spalte: d.range.start.character + 1,
    schwere: schweren[d.severity] || 'Info',
    text: d.message.slice(0, 300),
    quelle: d.source || null,
  }));
  return lage;
}

function gekuerzt(text) {
  if (text.length <= MAX_ZEILENLAENGE) return text;
  return `${text.slice(0, MAX_ZEILENLAENGE)} … (+${text.length - MAX_ZEILENLAENGE} Zeichen)`;
}

function aufraeumen(text) {
  const ohne = text
    .replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g, '')
    .replace(/\x1b\[[0-?]*[ -\/]*[@-~]/g, '')
    .replace(/\x1b[@-Z\\-_]/g, '');
  return ohne.split('\n').map(z => z.split('\r').filter(t => t.length).pop() || '').join('\n');
}

async function markieren(auftrag) {
  const ziel = vscode.Uri.file(auftrag.pfad);
  let editor = vscode.window.visibleTextEditors.find(e => e.document.uri.fsPath === ziel.fsPath);
  if (!editor) {
    const doc = await vscode.workspace.openTextDocument(ziel);
    editor = await vscode.window.showTextDocument(doc, { preserveFocus: true, preview: true });
  }
  entmarkieren();
  const index = Math.min(Math.max(1, auftrag.zeile), editor.document.lineCount) - 1;
  const zeile = editor.document.lineAt(index);
  const anfang = zeile.firstNonWhitespaceCharacterIndex;
  const ende = Math.max(anfang, zeile.text.trimEnd().length);
  editor.setDecorations(markierung, [new vscode.Range(index, anfang, index, ende)]);
  editor.revealRange(zeile.range, vscode.TextEditorRevealType.InCenterIfOutsideViewport);
  return { ok: true };
}

async function zeigen(auftrag) {
  const ziel = vscode.Uri.file(auftrag.pfad);
  const editor = vscode.window.visibleTextEditors.find(e => e.document.uri.fsPath === ziel.fsPath);
  if (!editor) return { ok: false, fehler: 'Datei nicht offen' };
  const letzte = editor.document.lineCount - 1;
  const von = Math.min(Math.max(0, auftrag.von - 1), letzte);
  const bis = Math.min(Math.max(von, auftrag.bis - 1), letzte);
  editor.revealRange(new vscode.Range(von, 0, bis, 0), vscode.TextEditorRevealType.InCenterIfOutsideViewport);
  return { ok: true };
}

let stiftArten = [];
const FARBEN = { rot: '#ff6b6b', gruen: '#5cd68a', 'grün': '#5cd68a', blau: '#6bb5ff', gelb: '#ffd666', lila: '#c29eff' };

function stift(auftrag) {
  const ziel = vscode.Uri.file(auftrag.pfad);
  const editor = vscode.window.visibleTextEditors.find(e => e.document.uri.fsPath === ziel.fsPath);
  if (!editor) return { ok: false, fehler: 'Datei nicht offen' };
  const farbe = FARBEN[auftrag.farbe] || '#ffb84d';
  const schild = text => ({
    contentText: ' ' + text + ' ', color: '#ffffffef', backgroundColor: '#1c1c21eb', border: '1px solid #ffffff2e', margin: '0 0 0 14px',
  });
  const formen = {
    ring: { border: '1.5px solid ' + farbe, borderRadius: '5px', backgroundColor: farbe + '1f' },
    strich: { textDecoration: 'underline 1.5px ' + farbe },
    marker: { backgroundColor: farbe + '38', borderRadius: '3px' },
    spot: { backgroundColor: farbe + '38', borderRadius: '3px' },
    klammer: { isWholeLine: true, backgroundColor: farbe + '12', borderWidth: '0 0 0 2.5px', borderStyle: 'solid', borderColor: farbe },
    notiz: { after: schild(auftrag.text || '') },
    tausch: { textDecoration: 'line-through 1.5px ' + FARBEN.rot, backgroundColor: FARBEN.rot + '24', after: { ...schild(auftrag.text || ''), color: FARBEN.gruen } },
    nummer: { before: { contentText: ' ' + (auftrag.text || '1') + ' ', color: '#000000d9', backgroundColor: farbe, margin: '0 6px 0 0' } },
    blass: { opacity: '0.35' },
  };
  const form = formen[auftrag.form];
  if (!form) return { ok: false, fehler: 'unbekannte Form' };
  const doc = editor.document;
  const zeile = Math.min(Math.max(1, auftrag.zeile), doc.lineCount) - 1;
  const bisZeile = Math.min(Math.max(zeile + 1, auftrag.bisZeile || zeile + 1), doc.lineCount) - 1;
  const ende = doc.lineAt(zeile).text.length;
  const bereich = auftrag.form === 'notiz'
    ? new vscode.Range(zeile, ende, zeile, ende)
    : auftrag.von === undefined
      ? new vscode.Range(zeile, doc.lineAt(zeile).firstNonWhitespaceCharacterIndex, bisZeile, doc.lineAt(bisZeile).text.length)
      : new vscode.Range(zeile, auftrag.von, zeile, auftrag.bis);
  const art = vscode.window.createTextEditorDecorationType({ ...form, rangeBehavior: vscode.DecorationRangeBehavior.ClosedClosed });
  stiftArten.push(art);
  editor.setDecorations(art, [bereich]);
  editor.revealRange(bereich, vscode.TextEditorRevealType.InCenterIfOutsideViewport);
  return { ok: true };
}

function stiftWeg() {
  for (const art of stiftArten) art.dispose();
  stiftArten = [];
  return { ok: true };
}

function entmarkieren() {
  for (const editor of vscode.window.visibleTextEditors) editor.setDecorations(markierung, []);
  return { ok: true };
}

module.exports = { activate, deactivate };
