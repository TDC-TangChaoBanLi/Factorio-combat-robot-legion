-- 快速 Lua 语法检查（预筛，不是权威校验）
--
-- 用 LuaJIT 2.1（Lua 5.1 方言）逐个 loadfile 所有 .lua 文件。
-- Factorio 2.x 使用 Lua 5.2，本工具只用于在跑 17 秒的 Factorio 测试前
-- 把语法错误在 0.2 秒内抓出来；语义/原型错误仍以 Factorio 为准。
--
-- 用法: luajit tools/luacheck.lua <mod根目录>

local root = arg[1] or "."
root = root:gsub("/", "\\"):gsub("\\$", "")

local files = {}
local pipe = io.popen('dir /b /s "' .. root .. '\\*.lua" 2>nul')
if pipe then
  for line in pipe:lines() do
    -- 排除本地测试夹具（含 .harness 的路径）
    if not line:find("%.harness") then
      files[#files + 1] = line
    end
  end
  pipe:close()
end

table.sort(files)

local bad = 0
for _, file in ipairs(files) do
  local chunk, err = loadfile(file)
  if not chunk then
    bad = bad + 1
    print("SYNTAX ERROR: " .. err)
  end
end

print(string.format("%d file(s) checked, %d syntax error(s)", #files, bad))
os.exit(bad == 0 and 0 or 1)
