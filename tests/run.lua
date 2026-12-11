-- Run with:  lua5.4 tests/run.lua   (from the repository root)
package.path = "./tests/?.lua;./src/?.lua;" .. package.path

local mock = require("mock_aseprite")
local Core = dofile("src/core.lua")

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("ok   " .. name)
  else
    failed = failed + 1
    print("FAIL " .. name .. "\n     " .. tostring(err))
  end
end

local function approx(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) end

-- a 16x16 source buffer with a vertical stripe pattern
local function stripeBuffer(x, y, w, h)
  local b = Core.newBuffer(x, y, w, h)
  for j = 0, h - 1 do
    for i = 0, w - 1 do
      local k = j * w + i + 1
      b.r[k] = (i % 2 == 0) and 255 or 0
      b.g[k] = (j * 16) % 256
      b.b[k] = 100
      b.a[k] = 255
    end
  end
  return b
end

local function sameBuffer(a, b)
  if a.w ~= b.w or a.h ~= b.h then return false end
  for i = 1, a.w * a.h do
    if not (approx(a.r[i], b.r[i], 1e-3) and approx(a.a[i], b.a[i], 1e-3)
            and approx(a.g[i], b.g[i], 1e-3) and approx(a.b[i], b.b[i], 1e-3)) then
      return false
    end
  end
  return true
end

------------------------------------------------------------------------------
-- Core
------------------------------------------------------------------------------

test("wave shapes stay in [-1, 1]", function()
  for _, wt in ipairs(Core.WAVE_TYPES) do
    local p = Core.defaults(); p.waveType = wt; p.speed = 2
    for _, t in ipairs { 0, 0.3, 0.77 } do
      local f = Core.waveFunc(p, t)
      for i = -200, 200 do
        local v = f(i / 37)
        assert(v >= -1.0000001 and v <= 1.0000001, wt .. " out of range: " .. v)
      end
    end
  end
end)

test("periodic shapes have period 1 and start at 0", function()
  for _, wt in ipairs { "Sine", "Triangle", "Sawtooth", "Circle" } do
    local p = Core.defaults(); p.waveType = wt; p.speed = 0
    local f = Core.waveFunc(p, 0)
    assert(approx(f(0.1), f(1.1), 1e-9), wt .. " not periodic")
    assert(approx(f(0), 0, 1e-9), wt .. " f(0) ~= 0")
  end
end)

test("height 0 is identity", function()
  local src = stripeBuffer(0, 0, 16, 16)
  local p = Core.defaults(); p.height = 0; p.edgeMode = "Clamp"
  local out = Core.render(src, p, 0.25, { x = 0, y = 0, w = 16, h = 16 })
  assert(sameBuffer(src, out))
end)

test("every wave type loops seamlessly (t=0 == t=1)", function()
  for _, wt in ipairs(Core.WAVE_TYPES) do
    for _, spd in ipairs { 1, 2, -3 } do
      local src = stripeBuffer(2, 3, 16, 16)
      local p = Core.defaults()
      p.waveType = wt; p.speed = spd; p.height = 4; p.width = 7; p.direction = 30
      p.shading = true; p.antialias = true
      local region = Core.renderRegion(src, p, { x = 0, y = 0, w = 32, h = 32 })
      local a = Core.render(src, p, 0, region)
      local b = Core.render(src, p, 1, region)
      assert(sameBuffer(a, b), wt .. " speed " .. spd .. " does not loop")
    end
  end
end)

test("animation actually moves between frames", function()
  local src = stripeBuffer(0, 0, 16, 16)
  local p = Core.defaults(); p.height = 3; p.width = 8; p.direction = 0
  local region = Core.renderRegion(src, p, { x = 0, y = 0, w = 16, h = 16 })
  local a = Core.render(src, p, 0, region)
  local b = Core.render(src, p, 0.25, region)
  assert(not sameBuffer(a, b))
end)

test("top-edge pinning keeps the top row in place", function()
  local src = stripeBuffer(0, 0, 16, 16)
  local p = Core.defaults()
  p.height = 5; p.width = 6; p.direction = 180; p.pinning = "Top Edge"; p.edgeMode = "Clamp"
  local out = Core.render(src, p, 0.4, { x = 0, y = 0, w = 16, h = 16 })
  for x = 0, 15 do
    assert(out.r[x + 1] == src.r[x + 1], "top row moved at x=" .. x)
  end
  -- but the bottom rows do move
  local moved = false
  for x = 0, 15 do
    local i = 15 * 16 + x + 1
    if out.r[i] ~= src.r[i] then moved = true end
  end
  assert(moved, "bottom row did not move")
end)

test("all pin modes produce factors in [0, 1]", function()
  local box = { x = 0, y = 0, w = 20, h = 10 }
  for _, pm in ipairs(Core.PIN_TYPES) do
    local p = Core.defaults(); p.pinning = pm
    local f = Core.pinFunc(p, box)
    for y = 0, 10, 0.5 do for x = 0, 20, 0.5 do
      local v = f(x, y)
      assert(v >= 0 and v <= 1, pm .. " gave " .. v)
    end end
  end
end)

test("wrap edge mode leaves no transparent gaps", function()
  local src = stripeBuffer(0, 0, 16, 16)
  local p = Core.defaults(); p.height = 6; p.width = 9; p.edgeMode = "Wrap"; p.direction = 45
  local out = Core.render(src, p, 0.3, { x = 0, y = 0, w = 16, h = 16 })
  for i = 1, 256 do assert(out.a[i] == 255, "gap at " .. i) end
end)

test("shading changes colors, without it colors are untouched", function()
  local src = Core.newBuffer(0, 0, 16, 16)
  for i = 1, 256 do src.r[i], src.g[i], src.b[i], src.a[i] = 100, 100, 100, 255 end
  local p = Core.defaults(); p.height = 2; p.width = 8; p.edgeMode = "Clamp"
  local plain = Core.render(src, p, 0, { x = 0, y = 0, w = 16, h = 16 })
  for i = 1, 256 do assert(plain.r[i] == 100) end
  p.shading = true; p.highlight = 80; p.shadow = 80
  for _, mode in ipairs(Core.SHADING_MODES) do
    p.shadingMode = mode
    local sh = Core.render(src, p, 0, { x = 0, y = 0, w = 16, h = 16 })
    local lighter, darker = false, false
    for i = 1, 256 do
      if sh.r[i] > 100 then lighter = true end
      if sh.r[i] < 100 then darker = true end
    end
    assert(lighter and darker, mode .. " shading missing light or shadow")
  end
end)

test("sanitize fills defaults and rejects wrong types", function()
  local p = Core.sanitize { height = "big", width = 10, bogus = 1 }
  assert(p.height == Core.defaults().height)
  assert(p.width == 10)
  assert(p.bogus == nil)
end)

------------------------------------------------------------------------------
-- Plugin (with the mocked Aseprite API)
------------------------------------------------------------------------------

local plugin = { path = "src", preferences = {} }
local commands = {}
function plugin:newCommand(t) commands[t.id] = t end

local P = dofile("src/plugin.lua")
init(plugin)

assert(commands.WaveWarp, "command not registered")

local function paintSquare(sprite, layer, mode, x, y, size, frame)
  local img = Image(size, size, mode)
  for j = 0, size - 1 do for i = 0, size - 1 do
    local v
    if mode == ColorMode.RGB then v = app.pixelColor.rgba(200, (i * 20) % 256, 50, 255)
    elseif mode == ColorMode.GRAY then v = app.pixelColor.graya(150, 255)
    else v = ((i + j) % 2 == 0) and 3 or 4 end
    img:drawPixel(i, j, v)
  end end
  return sprite:newCel(layer, frame or 1, img, Point(x, y))
end

local function setActive(sprite, layer, frame)
  app.activeSprite = sprite
  app.activeLayer = layer
  app.activeFrame = sprite.frames[frame or 1]
  app.range = { isEmpty = true, layers = {} }
end

test("command is in Edit > FX", function()
  assert(commands.WaveWarp.group == "edit_fx")
end)

for _, mode in ipairs { ColorMode.RGB, ColorMode.GRAY, ColorMode.INDEXED } do
  test("generate creates an animation (color mode " .. mode .. ")", function()
    local s = mock.newSprite(32, 32, mode)
    local l = s:newLayer("L")
    paintSquare(s, l, mode, 8, 8, 12)
    setActive(s, l)
    local p = Core.defaults(); p.frames = 6; p.height = 3; p.width = 8; p.shading = true
    local before = app.transactions or 0
    local n = P.generate(s, { l }, p, 1)
    assert(n == 6, "expected 6 cels, got " .. n)
    assert(#s.frames == 6)
    assert((app.transactions or 0) == before + 1, "must be a single undo step")
    for f = 1, 6 do
      local cel = l:cel(f)
      assert(cel, "missing cel " .. f)
      assert(cel.image.colorMode == mode)
      assert(approx(s.frames[f].duration, 0.1))
    end
  end)
end

test("generate supports groups and multiple layers", function()
  local s = mock.newSprite(40, 40)
  local g = s:newGroup("G")
  local a = s:newLayer("A", g)
  local b = s:newLayer("B", g)
  paintSquare(s, a, ColorMode.RGB, 2, 2, 10)
  paintSquare(s, b, ColorMode.RGB, 20, 20, 10)
  setActive(s, g)
  local layers = P.targetLayers(s)
  assert(#layers == 2, "expected 2 layers from group, got " .. #layers)
  local p = Core.defaults(); p.frames = 4
  local n = P.generate(s, layers, p, 1)
  assert(n == 8, "expected 8 cels, got " .. n)
end)

test("apply to existing frames warps each frame's own cel (stacking)", function()
  local s = mock.newSprite(32, 32)
  local l = s:newLayer("L")
  for f = 2, 4 do s:newEmptyFrame(f) end
  for f = 1, 4 do paintSquare(s, l, ColorMode.RGB, 4 + f, 8, 10, f) end
  setActive(s, l)
  local p = Core.defaults(); p.sourceMode = Core.SOURCE_MODES[2]; p.frames = 10
  local plan = P.framePlan(s, p, 1)
  assert(#plan == 4, "existing mode must clamp to existing frames")
  local n = P.generate(s, { l }, p, 1)
  assert(n == 4)
  assert(#s.frames == 4, "existing mode must not add frames")
  -- frame 4's source was at x=8; the result must still be near it
  local c4 = l:cel(4)
  assert(c4.position.x >= 8 - 4 and c4.position.x <= 8 + 4, "frame 4 used wrong source")
  -- applying a second effect on top works (stacking)
  p.direction = 0
  assert(P.generate(s, { l }, p, 1) == 4)
end)

test("generate starting at a later frame keeps earlier frames", function()
  local s = mock.newSprite(32, 32)
  local l = s:newLayer("L")
  s:newEmptyFrame(2)
  paintSquare(s, l, ColorMode.RGB, 4, 4, 8, 1)
  paintSquare(s, l, ColorMode.RGB, 10, 10, 8, 2)
  local first = l:cel(1)
  setActive(s, l, 2)
  local p = Core.defaults(); p.frames = 5
  assert(P.generate(s, { l }, p, 2) == 5)
  assert(#s.frames == 6)
  assert(l:cel(1) == first, "frame 1 must be untouched")
end)

test("full dialog flow: preview, presets, generate, reset", function()
  local s = mock.newSprite(48, 32)
  local l = s:newLayer("L")
  paintSquare(s, l, ColorMode.RGB, 10, 6, 16)
  setActive(s, l)
  commands.WaveWarp.onclick()
  local d = mock.lastDialog
  assert(d.shown, "dialog not shown")
  assert(mock.lastPaint and mock.lastPaint.draws == 1, "preview not drawn")
  local w = d.widgets
  assert(d.showOptions.autoscrollbars, "scrollbars must be enabled when the dialog overflows")
  assert(d.selectedTab == "Wave")
  assert(w.waveType.tab == "Wave" and w.pinning.tab == "Edges")
  assert(w.shading.tab == "Light" and w.frames.tab == "Frames" and w.preset.tab == "Presets")
  assert(w.preview.tab == nil and w.generate.tab == nil and w.close.tab == nil,
    "preview and actions must be accessible from every tab")

  -- timer ticks advance the preview
  local tm = mock.lastTimer
  assert(tm and tm.running)
  for _ = 1, 3 do tm.ontick() end
  assert(w.frameLabel.text:match("Frame 4 / 12"), w.frameLabel.text)

  -- change every kind of widget
  w.waveType.option = "Smooth Noise"; w.waveType.onchange()
  w.height.value = 5; w.height.onchange()
  w.pinning.option = "Center"; w.pinning.onchange()
  w.shading.selected = true; w.shading.onclick()
  w.antialias.selected = true; w.antialias.onclick()
  w.frames.text = "8"; w.frames.onchange()
  w.duration.text = "50"; w.duration.onchange()
  assert(mock.lastTimer.interval == 0.05)
  w.zoom.option = "4x"; w.zoom.onchange()
  for _ = 1, 10 do mock.lastTimer.ontick() end

  -- presets
  w.preset.option = "Flag (pinned left)"
  for _, b in ipairs(d.order) do if b.kind == "button" and b.text == "Load" then b.onclick() end end
  assert(w.pinning.option == "Left Edge", "preset not loaded")

  -- save a user preset (nested dialog: emulate pressing Save)
  local realDialog = Dialog
  Dialog = function(o)
    local nd = realDialog(o)
    nd.show = function(self)
      self.widgets.name.text = "My wave"
      self.widgets.ok.pressed = true
    end
    return nd
  end
  for _, b in ipairs(d.order) do if b.kind == "button" and b.text == "Save..." then b.onclick() end end
  Dialog = realDialog
  assert(plugin.preferences.userPresets["My wave"], "user preset not saved")
  assert(w.preset.option == "* My wave")
  for _, b in ipairs(d.order) do if b.kind == "button" and b.text == "Delete" then b.onclick() end end
  assert(plugin.preferences.userPresets["My wave"] == nil, "user preset not deleted")

  -- generate
  w.generate.onclick()
  assert(#s.frames == 12, "expected 12 frames after Flag preset, got " .. #s.frames)
  assert(w.status.text:match("Generated 12"), w.status.text)

  -- reset
  w.reset.onclick()
  assert(w.waveType.option == "Sine" and w.height.value == 3 and w.pinning.option == "None")

  -- close saves last params
  d:close()
  assert(not mock.lastTimer.running)
  assert(plugin.preferences.lastParams and plugin.preferences.lastParams.waveType == "Sine")
end)

test("dialog refuses without image layers", function()
  local s = mock.newSprite(8, 8)
  local g = s:newGroup("empty")
  setActive(s, g)
  local n = #app.alerts
  commands.WaveWarp.onclick()
  assert(#app.alerts == n + 1)
end)

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
