const GEHEIM = [/\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}/, /-----BEGIN [A-Z ]*PRIVATE KEY-----/, /\bAKIA[0-9A-Z]{16}\b/, /\bgh[pousr]_[A-Za-z0-9]{20,}\b/];
const SCHEMA = /^(?:jdbc:)?[a-z][a-z0-9+.-]*:\/\//i;
// auch eine leere Userinfo (`://@`) zählt, sonst schlüpft ein Rest wie `@admin:pw@host` durch (D13)
const USERINFO_TEIL = /^((?:jdbc:)?[a-z][a-z0-9+.-]*:\/\/)([^/@\s]*)@/i;
// Spec 16.2: bares $NAME ist kein Platzhalter (ausserhalb von Shell ein Literal)
const PLATZHALTER = /^(?:%s|\$\{[A-Za-z_][A-Za-z0-9_]*\})$/;
const NUTZERNAME = /^[A-Za-z0-9._-]{1,40}$/;
const TOKEN_PARAM = /[?&](key|token|sig|signature|secret|password|pass|apikey|api_key|access_token)=/i;
const GIT_REF = /^(?:[0-9a-f]{40}|[0-9a-f]{64})$/;
const GIT_VORSEGMENT = new Set(['tree', 'blob', 'commit', 'commits', 'raw']);

export function istZufallswert(k) {
  if (k.length < 20) return false;
  const stuecke = k.split(/[-_]+/).filter(Boolean);
  const gesamt = stuecke.reduce((n, s) => n + s.length, 0);
  const gemischt = stuecke
    .filter(s => /[A-Za-z]/.test(s) && /[0-9]/.test(s))
    .reduce((n, s) => n + s.length, 0);
  return gemischt * 2 >= gesamt;
}

// Spec 16.2: geheimer Teil (Passwort, ohne Doppelpunkt der Nutzername) ist genau ein Platzhalter
function istPlatzhalterUserinfo(userinfo) {
  const i = userinfo.indexOf(':');
  if (i < 0) return PLATZHALTER.test(userinfo);
  const nutzer = userinfo.slice(0, i), passwort = userinfo.slice(i + 1);
  if (!PLATZHALTER.test(passwort)) return false;
  return PLATZHALTER.test(nutzer) || (NUTZERNAME.test(nutzer) && !istZufallswert(nutzer));
}

const hatZufallslauf = text => (text.match(/[A-Za-z0-9_-]+/g) ?? []).some(istZufallswert);

function queryZufall(w) {
  const ohneFragment = w.split('#')[0], q = ohneFragment.indexOf('?');
  if (q < 0) return false;
  return ohneFragment.slice(q + 1).split('&').some(paar => {
    const i = paar.indexOf('=');
    return hatZufallslauf(i < 0 ? paar : paar.slice(i + 1));
  });
}

function pfadZufall(w) {
  let rest;
  if (SCHEMA.test(w)) rest = w.replace(SCHEMA, '').replace(/^[^/?#]*/, '');
  else if (w.startsWith('/')) rest = w;
  else return false;
  const segmente = rest.split(/[?#]/)[0].split('/').filter(Boolean);
  return segmente.some((s, i) => {
    if (GIT_REF.test(s) && i > 0 && GIT_VORSEGMENT.has(segmente[i - 1])) return false;
    return hatZufallslauf(s);
  });
}

export function pruefeRohwert(wert) {
  const w = String(wert ?? '').trim();
  if (GEHEIM.some(m => m.test(w))) return { status: 'geheimnis', grund: 'Geheimnismuster' };
  const ui = USERINFO_TEIL.exec(w);
  if (ui) {
    if (!istPlatzhalterUserinfo(ui[2])) return { status: 'url_anteil', grund: 'Userinfo in URL' };
    const restWert = ui[1] + w.slice(ui[0].length);
    // jedes weitere @ vor dem ersten / ? # (auch nach Leerraum): echte Userinfo reicht bis zum letzten @ (Spec 16.2)
    if (/^[^/?#]*@/.test(w.slice(ui[0].length))) return { status: 'url_anteil', grund: 'Userinfo in URL' };
    const rest = pruefeRohwert(restWert);
    return rest.status === 'ok' ? { status: 'reduziert', grund: 'Userinfo-Platzhalter verworfen' } : rest;
  }
  if (TOKEN_PARAM.test(w)) return { status: 'url_anteil', grund: 'Token-Parameter im Query' };
  if (queryZufall(w)) return { status: 'url_anteil', grund: 'langer Zufallswert im Query' };
  if (pfadZufall(w)) return { status: 'url_anteil', grund: 'langer Zufallswert im Pfad' };
  if (/[?#]/.test(w)) return { status: 'reduziert', grund: 'Query/Fragment verworfen' };
  return { status: 'ok' };
}
