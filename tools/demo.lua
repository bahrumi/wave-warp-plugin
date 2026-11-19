-- Renders demo frames as PPM-like raw dumps for docs (lua5.4 tools/demo.lua OUTDIR)
local Core = dofile("src/core.lua")
local out = arg[1]
local W, H = 40, 40
local function flag()
  local b = Core.newBuffer(8, 6, 26, 18)
  for y = 0, 17 do for x = 0, 25 do
    local i = y * 26 + x + 1
    local stripe = (y // 6)
    local cols = { {220,60,60}, {240,240,240}, {60,90,200} }
    local c = cols[stripe + 1]
    b.r[i], b.g[i], b.b[i], b.a[i] = c[1], c[2], c[3], 255
  end end
  -- pole
  return b
end
local demos = {
  { "flag", { waveType="Sine", height=2, width=20, direction=90, speed=1, pinning="Left Edge",
              shading=true, shadingMode="Detailed", highlight=35, shadow=35, bands=1 } },
  { "noise", { waveType="Smooth Noise", height=2, width=6, direction=0, speed=2 } },
  { "square", { waveType="Square", height=2, width=6, direction=180, speed=1 } },
  { "circle", { waveType="Circle", height=3, width=14, direction=45, speed=1, pinning="Center", antialias=true } },
}
for _, d in ipairs(demos) do
  local p = Core.defaults()
  for k, v in pairs(d[2]) do p[k] = v end
  local src = flag()
  for f = 0, 11 do
    local o = Core.render(src, p, f / 12, { x = 0, y = 0, w = W, h = H })
    local fh = io.open(string.format("%s/%s_%02d.raw", out, d[1], f), "wb")
    for i = 1, W * H do
      local a = o.a[i] / 255
      local function c(v) return string.char(math.floor(v * a + 40 * (1 - a) + 0.5)) end
      fh:write(c(o.r[i]), c(o.g[i]), c(o.b[i]))
    end
    fh:close()
  end
end
