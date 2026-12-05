--[[
  极简断言库：不依赖任何框架，LuaJIT 与 Factorio 都能跑。
  用法：
      local T = require("tests.unit.spec").new("apply")
      T:eq(actual, expected, "说明")
      T:report()   -- 返回失败数，并打印汇总
]]

local Spec = {}
Spec.__index = Spec

function Spec.new(name, verbose)
  return setmetatable({ name = name, passed = 0, failed = 0, verbose = verbose ~= false }, Spec)
end

function Spec:eq(actual, expected, message)
  if actual == expected then
    self.passed = self.passed + 1
    if self.verbose then
      print(string.format("  ok   %s = %s", message, tostring(actual)))
    end
  else
    self.failed = self.failed + 1
    print(string.format("  FAIL %s: expected %s, got %s", message, tostring(expected), tostring(actual)))
  end
end

function Spec:ne(actual, unexpected, message)
  if actual ~= unexpected then
    self.passed = self.passed + 1
  else
    self.failed = self.failed + 1
    print(string.format("  FAIL %s: value must not be %s", message, tostring(unexpected)))
  end
end

function Spec:truthy(value, message)
  self:eq(not not value, true, message)
end

function Spec:report()
  local status = self.failed == 0 and "PASS" or "FAIL"
  print(string.format("[%s] %s: %d passed, %d failed", status, self.name, self.passed, self.failed))
  return self.failed
end

return Spec
