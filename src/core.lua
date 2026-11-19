-- Wave Warp - core math (no Aseprite API dependency, so it can be unit tested
-- with a plain Lua 5.4 interpreter).
--
-- Buffers are plain tables:
--   { x = <sprite x>, y = <sprite y>, w = <width>, h = <height>,
--     r = {...}, g = {...}, b = {...}, a = {...} }   -- flat arrays, 1-based
-- index = y * w + x + 1 (x, y local to the buffer).

local Core = {}

local floor, sqrt, sin, cos, abs, min, max, pi =
  math.floor, math.sqrt, math.sin, math.cos, math.abs, math.min, math.max, math.pi
local TAU = 2 * pi

Core.WAVE_TYPES = {
  "Sine", "Square", "Triangle", "Sawtooth", "Circle",
  "Semicircle", "Uncircle", "Noise", "Smooth Noise",
}

Core.PIN_TYPES = {
  "None", "All Edges", "Center", "Horizontal Edges", "Vertical Edges",
  "Top Edge", "Bottom Edge", "Left Edge", "Right Edge",
}

Core.EDGE_MODES = { "Transparent", "Clamp", "Wrap" }
Core.SHADING_MODES = { "Smooth", "Detailed" }
Core.SOURCE_MODES = { "Generate from current cel", "Apply to existing frames" }

function Core.defaults()
  return {
    waveType = "Sine",
    height = 3,          -- amplitude in pixels
    width = 24,          -- wavelength in pixels
    direction = 90,      -- degrees, 0 = up, 90 = right (direction of travel)
    speed = 1,           -- wave cycles per animation loop (integer => seamless)
    phase = 0,           -- degrees
    seed = 1,            -- for the noise types
    pinning = "None",
    pinFalloff = 100,    -- % of the content size used for the pin ramp
    edgeMode = "Transparent",
    antialias = false,
    shading = false,
    shadingMode = "Detailed",
    lightAngle = 0,      -- degrees, rotates where light/shadow fall on the wave
    highlight = 40,      -- %
    shadow = 40,         -- %
    bands = 2,           -- quantization levels for "Detailed"
    highlightColor = { r = 255, g = 255, b = 255, a = 255 },
    shadowColor = { r = 0, g = 0, b = 0, a = 255 },
    sourceMode = "Generate from current cel",
    frames = 12,
    duration = 100,      -- ms per frame
  }
end

function Core.copy(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = Core.copy(v) end
  return c
end

-- Fill missing / invalid keys from defaults (used for presets & preferences).
function Core.sanitize(p)
  local d = Core.defaults()
  local out = {}
  for k, v in pairs(d) do
    local pv = p and p[k]
    if pv ~= nil and type(pv) == type(v) then
      out[k] = Core.copy(pv)
    else
      out[k] = Core.copy(v)
    end
  end
  return out
end

------------------------------------------------------------------------------
-- Noise (deterministic, periodic in time so animations loop seamlessly)
------------------------------------------------------------------------------

local function hash(i, j, seed)
  local h = (i * 374761393 + j * 668265263 + seed * 1442695041) & 0xffffffff
  h = ((h ~ (h >> 13)) * 1274126177) & 0xffffffff
  h = h ~ (h >> 16)
  return (h & 0xffff) / 32767.5 - 1.0
end

local function smoothstep(t) return t * t * (3 - 2 * t) end

-- value noise in (u, tau); tau is periodic with integer period `period`
local function noise2(u, tau, period, seed, smooth)
  local iu = floor(u)
  local fu = u - iu
  local it = floor(tau)
  local ft = tau - it
  local j0 = it % period
  local j1 = (it + 1) % period
  if smooth then
    fu = smoothstep(fu)
  end
  ft = smoothstep(ft)
  local a = hash(iu, j0, seed)
  local b = hash(iu + 1, j0, seed)
  local c = hash(iu, j1, seed)
  local d = hash(iu + 1, j1, seed)
  local v0 = a + (b - a) * fu
  local v1 = c + (d - c) * fu
  return v0 + (v1 - v0) * ft
end

------------------------------------------------------------------------------
-- Wave shapes: f(u) with u in "cycles", returning [-1, 1].
-- All periodic shapes are aligned so that f(0) = 0 rising (like sine).
------------------------------------------------------------------------------

local function frac(x) return x - floor(x) end

local shapes = {}
shapes["Sine"] = function(u) return sin(TAU * u) end
shapes["Square"] = function(u) return (frac(u) < 0.5) and 1 or -1 end
shapes["Triangle"] = function(u) return 1 - 4 * abs(frac(u + 0.25) - 0.5) end
shapes["Sawtooth"] = function(u) return 2 * frac(u + 0.5) - 1 end
shapes["Circle"] = function(u)
  local f = frac(u)
  local half = (f < 0.5) and 1 or -1
  local x = ((f % 0.5) * 4) - 1
  return half * sqrt(max(0, 1 - x * x))
end
shapes["Semicircle"] = function(u)
  local x = frac(u) * 2 - 1
  return sqrt(max(0, 1 - x * x)) * 2 - 1
end
shapes["Uncircle"] = function(u)
  local x = frac(u) * 2 - 1
  return (1 - sqrt(max(0, 1 - x * x))) * 2 - 1
end

-- Returns a function(uSpace, uScrolled) -> value in [-1, 1] for the given time.
-- Periodic waves use the scrolled coordinate; noise types evolve over time
-- in place (scrolling noise would not loop).
function Core.waveFunc(p, t)
  local wt = p.waveType
  if wt == "Noise" or wt == "Smooth Noise" then
    local spd = abs(floor(p.speed + 0.5))
    local period = max(1, spd)
    local tau = t * spd
    local seed = floor(p.seed)
    if wt == "Noise" then
      -- jagged: linear interpolation on a denser lattice
      return function(u)
        return noise2(u * 4, tau, period, seed, false)
      end
    else
      return function(u)
        return noise2(u, tau, period, seed, true)
      end
    end
  end
  local f = shapes[wt] or shapes["Sine"]
  local shift = p.speed * t
  return function(u) return f(u - shift) end
end

------------------------------------------------------------------------------
-- Pinning: returns a 0..1 factor multiplying the displacement.
------------------------------------------------------------------------------

local function clamp01(v)
  if v < 0 then return 0 elseif v > 1 then return 1 else return v end
end

function Core.pinFunc(p, box)
  local mode = p.pinning
  if mode == "None" or not box or box.w <= 0 or box.h <= 0 then
    return function() return 1 end
  end
  local bx, by = box.x, box.y
  local bw, bh = max(1, box.w), max(1, box.h)
  local fall = max(0.01, (p.pinFalloff or 100) / 100)
  local function n(x, y)
    return (x - bx) / bw, (y - by) / bh
  end
  local function ramp(v) return clamp01(v / fall) end
  local fn
  if mode == "Top Edge" then
    fn = function(x, y) local _, ny = n(x, y); return ramp(ny) end
  elseif mode == "Bottom Edge" then
    fn = function(x, y) local _, ny = n(x, y); return ramp(1 - ny) end
  elseif mode == "Left Edge" then
    fn = function(x, y) local nx = n(x, y); return ramp(nx) end
  elseif mode == "Right Edge" then
    fn = function(x, y) local nx = n(x, y); return ramp(1 - nx) end
  elseif mode == "Horizontal Edges" then
    fn = function(x, y) local _, ny = n(x, y); return ramp(1 - abs(2 * ny - 1)) end
  elseif mode == "Vertical Edges" then
    fn = function(x, y) local nx = n(x, y); return ramp(1 - abs(2 * nx - 1)) end
  elseif mode == "All Edges" then
    fn = function(x, y)
      local nx, ny = n(x, y)
      return ramp(min(1 - abs(2 * nx - 1), 1 - abs(2 * ny - 1)))
    end
  elseif mode == "Center" then
    fn = function(x, y)
      local nx, ny = n(x, y)
      local dx, dy = 2 * nx - 1, 2 * ny - 1
      return ramp(sqrt(dx * dx + dy * dy))
    end
  else
    fn = function() return 1 end
  end
  return function(x, y) return clamp01(fn(x, y)) end
end

------------------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------------------

function Core.newBuffer(x, y, w, h)
  local b = { x = x, y = y, w = w, h = h, r = {}, g = {}, b = {}, a = {} }
  local n = w * h
  local R, G, B, A = b.r, b.g, b.b, b.a
  for i = 1, n do R[i] = 0; G[i] = 0; B[i] = 0; A[i] = 0 end
  return b
end

-- Bounding box (sprite coordinates) of non-transparent pixels, or nil.
function Core.contentBounds(buf)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  local w, A = buf.w, buf.a
  for y = 0, buf.h - 1 do
    local row = y * w
    for x = 0, w - 1 do
      if A[row + x + 1] > 0 then
        if x < x0 then x0 = x end
        if x > x1 then x1 = x end
        if y < y0 then y0 = y end
        if y > y1 then y1 = y end
      end
    end
  end
  if x1 < x0 then return nil end
  return { x = buf.x + x0, y = buf.y + y0, w = x1 - x0 + 1, h = y1 - y0 + 1 }
end

function Core.intersect(a, b)
  local x0, y0 = max(a.x, b.x), max(a.y, b.y)
  local x1, y1 = min(a.x + a.w, b.x + b.w), min(a.y + a.h, b.y + b.h)
  if x1 <= x0 or y1 <= y0 then return nil end
  return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
end

-- Region that has to be rendered for a source buffer, clipped to `clip`
-- (normally the sprite bounds).
function Core.renderRegion(src, p, clip)
  local box = { x = src.x, y = src.y, w = src.w, h = src.h }
  if p.edgeMode == "Transparent" then
    local m = math.ceil(abs(p.height)) + 1
    box = { x = box.x - m, y = box.y - m, w = box.w + 2 * m, h = box.h + 2 * m }
  end
  if clip then return Core.intersect(box, clip) end
  return box
end

------------------------------------------------------------------------------
-- Render
------------------------------------------------------------------------------

-- src:    source buffer (sprite coordinates)
-- p:      parameters
-- t:      normalized time 0..1 (frame / frameCount)
-- region: {x,y,w,h} output area in sprite coordinates
-- box:    optional content box for pinning (defaults to content of src)
function Core.render(src, p, t, region, box)
  local out = Core.newBuffer(region.x, region.y, region.w, region.h)
  local OR, OG, OB, OA = out.r, out.g, out.b, out.a
  local SR, SG, SB, SA = src.r, src.g, src.b, src.a
  local sx0, sy0, sw, sh = src.x, src.y, src.w, src.h
  if sw <= 0 or sh <= 0 then return out end

  box = box or Core.contentBounds(src)
  local pin = Core.pinFunc(p, box)
  local wave = Core.waveFunc(p, t)

  local th = math.rad(p.direction)
  local px, py = sin(th), -cos(th)       -- propagation direction
  local nx, ny = cos(th), sin(th)        -- displacement direction
  local width = max(1, p.width)
  local phase = p.phase / 360
  local amp = p.height
  local edge = p.edgeMode
  local aa = p.antialias

  local shading = p.shading and ((p.highlight or 0) > 0 or (p.shadow or 0) > 0)
  local la = math.rad(p.lightAngle or 0)
  local lc, ls = cos(la), sin(la)
  local hiK, shK = (p.highlight or 0) / 100, (p.shadow or 0) / 100
  local hc, sc = p.highlightColor, p.shadowColor
  local detailed = p.shadingMode == "Detailed"
  local bands = max(1, floor(p.bands or 2))
  local dh = 1 / 64

  -- fetch a source pixel (integer coords relative to the source buffer)
  local function fetch(ix, iy)
    if ix < 0 or iy < 0 or ix >= sw or iy >= sh then
      if edge == "Clamp" then
        ix = (ix < 0) and 0 or ((ix >= sw) and (sw - 1) or ix)
        iy = (iy < 0) and 0 or ((iy >= sh) and (sh - 1) or iy)
      elseif edge == "Wrap" then
        ix = ix % sw
        iy = iy % sh
      else
        return 0, 0, 0, 0
      end
    end
    local i = iy * sw + ix + 1
    return SR[i], SG[i], SB[i], SA[i]
  end

  local W, H = region.w, region.h
  local rx, ry = region.x, region.y
  for y = 0, H - 1 do
    local cy = ry + y + 0.5
    local row = y * W
    for x = 0, W - 1 do
      local cx = rx + x + 0.5
      local u = (cx * px + cy * py) / width + phase
      local w = wave(u)
      local pf = pin(cx, cy)
      local off = amp * w * pf
      -- source position in buffer-local pixel space (pixel centers at .5)
      local fx = cx - nx * off - sx0
      local fy = cy - ny * off - sy0
      local r, g, b, a
      if aa then
        local gx, gy = fx - 0.5, fy - 0.5
        local x0, y0 = floor(gx), floor(gy)
        local tx, ty = gx - x0, gy - y0
        local r00, g00, b00, a00 = fetch(x0, y0)
        local r10, g10, b10, a10 = fetch(x0 + 1, y0)
        local r01, g01, b01, a01 = fetch(x0, y0 + 1)
        local r11, g11, b11, a11 = fetch(x0 + 1, y0 + 1)
        local w00 = (1 - tx) * (1 - ty) * a00
        local w10 = tx * (1 - ty) * a10
        local w01 = (1 - tx) * ty * a01
        local w11 = tx * ty * a11
        local ws = w00 + w10 + w01 + w11
        a = ws
        if ws > 0 then
          r = (r00 * w00 + r10 * w10 + r01 * w01 + r11 * w11) / ws
          g = (g00 * w00 + g10 * w10 + g01 * w01 + g11 * w11) / ws
          b = (b00 * w00 + b10 * w10 + b01 * w01 + b11 * w11) / ws
        else
          r, g, b = 0, 0, 0
        end
      else
        r, g, b, a = fetch(floor(fx), floor(fy))
      end

      if a > 0 and shading then
        local d = (wave(u + dh) - wave(u - dh)) / (2 * dh) / TAU
        if d > 1 then d = 1 elseif d < -1 then d = -1 end
        local s = (lc * d + ls * w) * pf
        if detailed then
          s = floor(s * bands + 0.5) / bands
        end
        if s > 0 then
          local k = s * hiK * (hc.a or 255) / 255
          r = r + (hc.r - r) * k
          g = g + (hc.g - g) * k
          b = b + (hc.b - b) * k
        elseif s < 0 then
          local k = -s * shK * (sc.a or 255) / 255
          r = r + (sc.r - r) * k
          g = g + (sc.g - g) * k
          b = b + (sc.b - b) * k
        end
      end

      local i = row + x + 1
      OR[i], OG[i], OB[i], OA[i] = r, g, b, a
    end
  end
  return out
end

-- Alpha-composite `top` over `dst` (both buffers, sprite coordinates).
function Core.over(dst, top, opacity)
  opacity = (opacity or 255) / 255
  local reg = Core.intersect(dst, top)
  if not reg then return end
  for y = reg.y, reg.y + reg.h - 1 do
    for x = reg.x, reg.x + reg.w - 1 do
      local ti = (y - top.y) * top.w + (x - top.x) + 1
      local ta = top.a[ti] * opacity / 255
      if ta > 0 then
        local di = (y - dst.y) * dst.w + (x - dst.x) + 1
        local da = dst.a[di] / 255
        local oa = ta + da * (1 - ta)
        local function mix(tc, dc) return (tc * ta + dc * da * (1 - ta)) / oa end
        dst.r[di] = mix(top.r[ti], dst.r[di])
        dst.g[di] = mix(top.g[ti], dst.g[di])
        dst.b[di] = mix(top.b[ti], dst.b[di])
        dst.a[di] = oa * 255
      end
    end
  end
end

return Core
