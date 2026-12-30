const fs = require("fs"), assert = require("assert")
const names = "looksLikeMath calcInput calcResult asUrl rankApps findClips findBooks matchActions trimFiles parseColors sameRows narrow".split(" ")
const L = new Function(fs.readFileSync(__dirname + "/Logic.js", "utf8").replace(".pragma library", "") + `;return {${names}}`)()

for (const q of ["128*37", "5km in miles", "5 km to miles", "20% of 450", "sqrt(16)", "(2+3)*4", "10 USD in EUR", "$20 to inr", "3.5 / 2", "-4+9", "-40 C to F", "10 km to m"])
  assert.equal(L.looksLikeMath(q), true, q)
for (const q of ["7zip", "7-zip", "gta 5", "mp3 player", "2026-12-28", "python3", "e book", "24f2005206", "2026-12-16_15-07", "12 rules to live", "24 hours to go"])
  assert.equal(L.looksLikeMath(q), false, q)
const qalc = q => require("child_process").execFileSync("qalc", ["-t", "--", L.calcInput(q)], { encoding: "utf8" }).trim()
for (const [q, want] of [["5km in miles", "3.106855961 mi"], ["3 in to cm", "7.62 cm"], ["5 ft 3 in to cm", "160.02 cm"], ["10 in in cm", "25.4 cm"],
  ["2 in + 3 in", "5 in"], ["1,000*5", "5000"], ["20% of 1,500", "300"], ["10 / 20% of 50", "1"], ["100 F to C", "37.77777778 °C"], ["255 in hex", "0xFF"],
  ["1,00,000*5", "500000"], ["max(100,200)", "200"], ["2 kilos to pounds", "4.409245244 lb"], ["5 mins to sec", "300 s"], ["16 KB to B", "16000 B"], ["20% of $100", "$20"], ["20% of 1e3", "200"], ["root(100,2)", "10"], ["sqrt(1,000,000)", "1000"], ["16 gb to mb", "16000 MB"], ["20 celsius to f", "68 °F"], ["30 sec to min", "0.5 min"], ["100 C to fahrenheit", "212 °F"]])
  assert.equal(qalc(q), want, q)
assert.equal(L.calcResult("2-5", "−3"), "-3")
assert.equal(L.calcResult("5", "5"), "")
assert.equal(L.calcResult("2+3", "5\n"), "5")
assert.equal(L.calcResult("x", "error: bad"), "")
assert.equal(L.asUrl("github.com/a"), "https://github.com/a")
assert.equal(L.asUrl("localhost:3000"), "http://localhost:3000")
assert.equal(L.asUrl("install.sh"), "")

const apps = [{ id: "ff", name: "Firefox" }, { id: "fi", name: "Files" }, { id: "foot", name: "Foot" }]
assert.equal(L.rankApps(apps, "fi", {}, 5)[0].id, "fi")
assert.equal(L.rankApps(apps, "fi", { ff: 9 }, 5)[0].id, "ff")
assert.equal(L.rankApps(apps, "frefox", {}, 5)[0].id, "ff")
assert.equal(L.rankApps(apps, "zzz", {}, 5).length, 0)

const clips = [{ type: "text", text: "alpha" }, null, { type: "image", path: "/a.png", capturedAt: "28 Dec" }, { type: "text", text: "<b>beta</b>\n x" }]
assert.deepEqual(L.findClips(clips, "", 9).map(c => c.index), [0, 2, 3])
assert.equal(L.findClips(clips, "beta", 9)[0].index, 3)
assert.equal(L.findClips(clips, "screenshot", 9)[0].image, "/a.png")
assert.equal(L.findBooks([{ title: "Database Internals", shelf: "", format: "PDF" }], "intern data", 5).length, 1)
assert.equal(L.matchActions("screenshot").length, 2)
assert.deepEqual(L.trimFiles([1, 2, 3].map(i => ({ name: "a", path: "/" + i })), {}, 9).map(f => f.path), ["/1", "/2"])
assert.equal(L.rankApps([{ id: "com.github.PintaProject.Pinta", name: "Pinta" }], "github", {}, 5).length, 0)
assert.deepEqual(L.parseColors('mode = "dark"\nblue = "#9ab4d6"\n# red = "#ff0000"\n'), { blue: "#9ab4d6" })
const row = (o) => [{ key: "c", title: "a", entry: apps[0], clip: { index: 1, text: "a" }, ...o }]
assert.equal(L.sameRows(row({}), row({})), true)
assert.equal(L.sameRows([], []), true)
for (const o of [{ title: "b" }, { entry: apps[1] }, { clip: { index: 2, text: "a" } }, { clip: undefined }, { tag: "x" }])
  assert.equal(L.sameRows(row({}), row(o)), false, JSON.stringify(o))
assert.equal(L.sameRows(row({}), []), false)
const found = ["/a/Paper.pdf", "/a/pasta.txt", "/pap/x"], same = (x) => x
assert.deepEqual(L.narrow(found, "pa", "pa", same), found)
assert.deepEqual(L.narrow(found, "pa", "pap", same), ["/a/Paper.pdf", "/pap/x"])
assert.deepEqual(L.narrow(found, "pap", "pa", same), [])
assert.deepEqual(L.narrow(found, "", "pa", same), [])
assert.deepEqual(L.narrow(found, "\n", "pa", same), [])
console.log("ok")
