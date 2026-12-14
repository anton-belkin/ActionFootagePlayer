"use strict";
// A camera named by its file's tags (gyroflow-probe's lens_info.meta, vs-gyroflow's camera_meta.rs: an iPhone's, which
// Gyroflow doesn't read): its maker and model as they are ("iPhone 5s", not "i Phone 5 s"), which of the phone's cameras
// recorded it beside them, the camera filter by model, and the Lens row saying plainly why there's none
// (lens_info.missing). Gyroflow's run-together names are still spaced ("OsmoAction6": "Osmo Action 6").
//   cd library/ui-tests && npm install && npm test

const test = require("node:test");
const assert = require("node:assert/strict");
const { open, smallViews } = require("./page");
const { fake } = require("./fakeapp");

const A = "Day 1/A.MP4", B = "Day 1/B.MP4", C = "Day 1/C.MP4";
const opened = [];
test.afterEach(() => { while (opened.length) opened.pop().close(); });

// B: an iPhone 5s's front camera (no lens in Gyroflow's database); C: an iPhone 14 Pro's main camera, its lens from
// Gyroflow's database; A: an Osmo Action 6 as before
function views() {
  const v = smallViews();
  const p = v.footage.probes.items;
  const phone = (model, lens, extra) => Object.assign({ camera: "Apple " + model, color: null, mode: null, lens: "", water: false, stabilized_in_camera: null,
    width: 1280, height: 720, fps: 24, movie: { duration: 44.9, created: 1387618115 }, marks: null }, extra, {
    lens_info: Object.assign({ camera: "Apple " + model, lens: "", from: "", types: [], mode_key: "Apple " + model + " · " + lens.lens + " · 1280x720 · 24.04 fps",
      meta: Object.assign({ make: "Apple", model, software: "7.0.3", from: "QuickTime keys" }, lens) }, extra && extra.lens_info) });
  p["/F/" + B] = phone("iPhone 5s", { lens: "front", readout_ms: 24.056 }, { lens_info: { missing: "Gyroflow's lens database has nothing for the iPhone 5s" } });
  p["/F/" + C] = phone("iPhone 14 Pro", { lens: "wide", focal_35mm: 24, lens_model: "iPhone 14 Pro back camera 6.86mm f/1.78" },
    { lens_info: { lens: "Apple iPhone 14 Pro 1x, no readout (no votes)", from: "database" } });
  return v;
}
async function start() {
  const v = views();
  const app = fake(v, { changed: true });
  const page = await open({ views: v, commands: app.commands });
  opened.push(page);
  app.attach(page);
  page.get("S.view = 'footage'; S.path = ['Day 1']; S.q = ''; S.filters = {}; renderAll()");
  return { page };
}
const item = (page, id) => JSON.parse(page.get("JSON.stringify((() => { const it = DATA.footage.items.find((x) => x.id === " + JSON.stringify(id) + "); return { cam: it.cam, brand: it.brand, model: it.model, camLens: it.camLens, sub: it.sub }; })())"));

test("an iPhone named as its file says, with the camera that recorded it", async () => {
  const { page } = await start();
  assert.deepEqual(item(page, B), { cam: "Apple iPhone 5s", brand: "Apple", model: "iPhone 5s", camLens: "front camera", sub: "Apple iPhone 5s · front camera · no motion data" });
  assert.equal(item(page, C).camLens, "wide camera");
  // Gyroflow's names are spaced as before
  assert.equal(item(page, A).cam, "DJI Osmo Action 6");
});

test("the camera filter by model", async () => {
  const { page } = await start();
  page.get("buildFacets()");
  const cams = JSON.parse(page.get("JSON.stringify(FACETS.find((s) => s.id === 'src').facets.find((f) => f.id === 'cam').opts.map((o) => [o.label, (o.kids || []).map((k) => k.label)]))"));
  assert.deepEqual(cams, [["Apple", ["iPhone 14 Pro", "iPhone 5s"]], ["DJI", ["Osmo Action 6"]]]);
  const match = (id) => JSON.parse(page.get("JSON.stringify(DATA.footage.items.filter((it) => it.dir === 'Day 1' && findOpt(" + JSON.stringify(id) + ").fn(it)).map((it) => it.id))"));
  assert.deepEqual(match("cam:Apple|iPhone 5s"), [B]);
});

test("the info's Camera and Lens rows", async () => {
  const { page } = await start();
  const rows = (id) => {
    page.select(id);
    page.get("renderSide()");
    return page.get("Array.from(document.querySelectorAll('#side .kv')).map((r) => r.textContent).join('\\n')");
  };
  page.get("showTab('info')");
  const b = rows(B);
  assert.match(b, /CameraApple iPhone 5s, front camera/);
  assert.match(b, /LensNone: Gyroflow's lens database has nothing for the iPhone 5s/);
  const c = rows(C);
  assert.match(c, /CameraApple iPhone 14 Pro, wide camera/);
  assert.match(c, /LensApple iPhone 14 Pro 1x, no readout \(no votes\) · gyroflow’s database/);
});
