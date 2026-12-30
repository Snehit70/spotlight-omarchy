.pragma library
// Query logic with no QML types, so node can test it.

var MODES = [
  { id: "all", glyph: "󰕰", name: "All", hint: "Search apps, files, clipboard, books, pages" },
  { id: "files", glyph: "󰈔", name: "Files", hint: "Search files, or pick a recent one", pane: true },
  { id: "clipboard", glyph: "󰅍", name: "Clipboard", hint: "Search clipboard and screenshots", pane: true },
  { id: "books", glyph: "󰂺", name: "Books", hint: "Search your library", pane: true },
  { id: "calc", glyph: "󰃬", name: "Calculator", hint: "128*37, 5 km to miles, 20% of 450" },
  { id: "web", glyph: "󰖟", name: "Browser", hint: "Search Helium history and bookmarks" }
]

function modeIndex(id) {
  for (var i = 0; i < MODES.length; i++) if (MODES[i].id === id) return i
  return 0
}

var ACTIONS = [
  { id: "shot-region", glyph: "󰹑", title: "Screenshot a region", words: "screenshot region capture snip", cmd: "omarchy capture screenshot region copy" },
  { id: "shot-screen", glyph: "󰍹", title: "Screenshot the screen", words: "screenshot full screen capture", cmd: "omarchy capture screenshot fullscreen copy" },
  { id: "ocr", glyph: "󰊄", title: "Copy text from the screen", words: "ocr extract text screen", cmd: "omarchy capture text" },
  { id: "lock", glyph: "󰌾", title: "Lock screen", words: "lock screen", cmd: "omarchy system lock" }
]

function matchActions(q) {
  q = q.toLowerCase()
  if (q.length < 3) return []
  return ACTIONS.filter(function (a) {
    return q.split(/\s+/).every(function (w) {
      return a.words.split(" ").some(function (k) { return k.indexOf(w) === 0 })
    })
  })
}

var UNIT = "(?:[$€£₹]|(?:mi|miles?|m|kms?|cms?|mm|nm|met(?:er|re)s?|kilomet(?:er|re)s?|in|inch(?:es)?|ft|feet|foot|yd|yards?" +
  "|kgs?|g|mg|grams?|kilos?|lbs?|pounds?|oz|ounces?|stones?|tons?|tonnes?|m?l|lit(?:er|re)s?|cups?|gallons?" +
  "|s|secs?|seconds?|mins?|minutes?|h|hrs?|hours?|days?|weeks?|months?|years?|ms" +
  "|usd|eur|gbp|inr|jpy|cny|aud|cad|chf|sgd|aed|btc|dollars?|euros?|rupees?|yen" +
  "|°?[cfk]|celsius|fahrenheit|kelvin|[kmgt]?i?b|bytes?|bits?|hex|bin|binary|oct|octal|dec|decimal" +
  "|mph|kph|km/h|m/s|knots?|j|kj|k?cal|kwh|k?w|hp|pa|k?pa|bar|psi|atm|deg|degrees?|rad|radians?|acres?|hectares?))"

// In All, only a query that is clearly a sum or a conversion is worth a
// calculator row; "7zip", "gta 5", "2026-12-28" and "24 hours to go" are not.
function looksLikeMath(q) {
  q = q.trim()
  if (/^\d{4}-\d{1,2}(-\d{1,2}.*)?$/.test(q)) return false
  if (/^(sqrt|cbrt|sin|cos|tan|log|ln|abs)\s*\(?\s*[\d.(]/i.test(q)) return true
  if (!/^[-+(.\d$€£₹]/.test(q)) return false
  if (/^[\d.,]+\s*%\s*of\s+[$€£₹]?[\d.]/i.test(q)) return true
  if (new RegExp("^[-+]?[$€£₹]?[\\d.,]+.*\\s(in|to)\\s+" + UNIT + "$", "i").test(q)) return true
  return /[\d.)%!]\s*[-+*\/^×÷]\s*[-(.\d]/.test(q)
}

// Everyday unit names that mean something else, or nothing, to qalc.
var QALC_UNIT = {
  lbs: "lb", kgs: "kg", kilo: "kg", kilos: "kg", kms: "km", cms: "cm", sec: "s", secs: "s", mins: "min",
  KG: "kg", KM: "km", CM: "cm", MM: "mm", LB: "lb", OZ: "oz", FT: "ft", rupee: "INR", rupees: "INR", dollar: "USD", dollars: "USD", euro: "EUR", euros: "EUR", yen: "JPY",
  kb: "kB", mb: "MB", gb: "GB", tb: "TB", kib: "KiB", mib: "MiB", gib: "GiB", tib: "TiB",
  j: "J", kj: "kJ", kwh: "kWh", w: "W", kw: "kW", pa: "Pa", kpa: "kPa"
}

// Phrase a query the way qalc reads it.
function calcInput(q) {
  // 1,000 and 1,00,000 are one number; the comma in max(100,200) stays.
  q = q.trim()
  if (!/\b(max|min|gcd|lcm|log|mod|rem|root|atan2|hypot|binomial|comb|perm)\s*\(/i.test(q))
    q = q.replace(/\b\d{1,3}(,\d{2,3})*,\d{3}(?!\d)/g, function (n) { return n.replace(/,/g, "") })
  q = q.replace(/([\d.]+(?:e[-+]?\d+)?)\s*%\s*of\s+([$€£₹]?[\d.]+(?:e[-+]?\d+)?)/gi, "($1/100*$2)")
  // "in" is inches to qalc, so only the last one, before a unit, means "to".
  if (!/\sto\s/i.test(q)) q = q.replace(/^(.*\S)\s+in\s+([a-z°$€£₹][^+*\d]*)$/i, "$1 to $2")
  if (/\sto\s/i.test(q)) {
    q = q.replace(/[a-z]+/gi, function (w) {
      if (w.length > 1 && w === w.toUpperCase() && !QALC_UNIT.hasOwnProperty(w)) {
        var low = w.toLowerCase()
        return QALC_UNIT.hasOwnProperty(low) ? QALC_UNIT[low] : w
      }
      return QALC_UNIT.hasOwnProperty(w) ? QALC_UNIT[w] : w
    })
    // A bare C or F is coulomb or farad.
    q = q.replace(/^(-?[\d.]+)\s*°?(c|f|k|celsius|fahrenheit|kelvin)\s+to\s+°?(c|f|k|celsius|fahrenheit|kelvin)$/i, function (all, n, a, b) {
      var unit = function (u) { u = u[0].toUpperCase(); return u === "K" ? "K" : "°" + u }
      return n + " " + unit(a) + " to " + unit(b)
    })
  }
  // qalc splits miles into miles, yards and inches unless the unit has a minus.
  return q.replace(/ to (mi|miles?|ft|feet|foot|yd|yards?|lbs?|pounds?|h|hours?|minutes?|days?)$/i, " to -$1")
}

function calcResult(q, out) {
  var s = String(out || "").trim().split("\n").pop().trim().replace(/−/g, "-")  // a real minus, so it pastes as a number
  if (!s || /^(error|warning)/i.test(s)) return ""
  return s.replace(/\s+/g, "") === q.replace(/\s+/g, "") ? "" : s
}

function asUrl(q) {
  q = q.trim()
  if (/^https?:\/\/\S+$/i.test(q)) return q
  if (/^localhost(:\d+)?(\/\S*)?$/.test(q)) return "http://" + q
  return /^([a-z0-9-]+\.)+(com|org|net|io|dev|ai|app|in|co|me|edu|gov|xyz|gg|tv)(\/\S*)?$/i.test(q) ? "https://" + q : ""
}

function subsequence(needle, hay) {
  var i = 0
  for (var j = 0; j < hay.length && i < needle.length; j++) if (hay[j] === needle[i]) i++
  return i === needle.length
}

// A name match outranks habit; habit settles the order inside a tier.
function rankApps(apps, query, usage, limit) {
  var q = query.trim().toLowerCase(), scored = [], loose = []
  if (!q) return []
  apps.forEach(function (a) {
    var name = String(a.name || "").toLowerCase()
    var rest = [a.genericName, (a.keywords || []).join(" "), String(a.id).replace(/\.desktop$/, "").split(".").pop()].join(" ").toLowerCase()
    var habit = Math.min(15, (usage[a.id] || 0))
    var score = name === q ? 100 : name.indexOf(q) === 0 ? 80
      : name.split(/[\s\-_.]+/).some(function (w) { return w.indexOf(q) === 0 }) ? 60
      : q.length > 1 && name.indexOf(q) >= 0 ? 40 : q.length > 2 && rest.indexOf(q) >= 0 ? 20 : 0
    if (score) scored.push({ a: a, s: score + habit - name.length / 100 })
    else if (q.length > 3 && name[0] === q[0] && subsequence(q, name)) loose.push({ a: a, s: habit - name.length / 100 })
  })
  var best = scored.length ? scored : loose
  best.sort(function (x, y) { return y.s - x.s })
  return best.slice(0, limit).map(function (x) { return x.a })
}

function matches(text, q) {
  text = text.toLowerCase()
  return q.toLowerCase().split(/\s+/).every(function (w) { return text.indexOf(w) >= 0 })
}

function findBooks(books, q, limit) {
  return books.filter(function (b) { return matches(b.title + " " + b.shelf + " " + b.format, q) }).slice(0, limit)
}

// Checkouts of one project repeat the same file; two of a name are enough in All.
function trimFiles(files, shown, limit) {
  var count = {}
  return files.filter(function (f) {
    count[f.name] = (count[f.name] || 0) + 1
    return !shown[f.path] && count[f.name] <= 2
  }).slice(0, limit)
}

// Omarchy's clipboard history. `index` is the position the paste command
// expects, so it must be the one in the file, not in the filtered list.
function findClips(raw, q, limit) {
  var out = []
  for (var i = 0; i < raw.length && out.length < limit; i++) {
    var e = raw[i]
    if (!e || typeof e !== "object") continue
    if (e.type === "image" && e.path) {
      var shot = "Screenshot " + (e.capturedAt || "")
      if (!q || matches("image " + shot, q)) out.push({ index: i, image: String(e.path), mime: String(e.mime || "image/png"), title: "Screenshot", when: String(e.capturedAt || ""), text: "" })
    } else if (e.type === "text" && e.text) {
      var text = String(e.text).slice(0, 6000)
      if (!q || matches(text, q)) out.push({ index: i, image: "", mime: "", when: "", title: text.trim().replace(/\s+/g, " ").slice(0, 200), text: text })
    }
  }
  return out
}

// The theme's named colours, from its colors.toml.
function parseColors(toml) {
  var out = {}, line = /^\s*(\w+)\s*=\s*"(#[0-9a-fA-F]{6})"/gm, m
  while ((m = line.exec(toml))) out[m[1]] = m[2]
  return out
}

// Whether two lists would draw and act the same.
function sameRow(a, b) {
  var keys = Object.keys(b)
  return Object.keys(a).length === keys.length && keys.every(function(k) {
    return a[k] === b[k] || (k === "clip" && !!a[k] && !!b[k] && sameRow(a[k], b[k]))
  })
}
function sameRows(a, b) {
  return a.length === b.length && a.every(function(r, i) { return sameRow(r, b[i]) })
}

// What an earlier answer already says about a query that only adds to it.
function narrow(hits, from, to, textOf) {
  if (from === to) return hits
  if (!from || to.indexOf(from) !== 0) return []
  return hits.filter(function(h) { return matches(textOf(h), to) })
}
