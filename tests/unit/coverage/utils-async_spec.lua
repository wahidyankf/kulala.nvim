local Async = require("kulala.utils.async")
local Logger = require("kulala.logger")

local assert = require("luassert")

describe("kulala.utils.async", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
  end)

  after_each(function()
    snapshot:revert()
  end)

  describe("co_resume", function()
    it("resumes a suspended coroutine and returns what it yields or returns", function()
      local co = coroutine.create(function(first)
        local second = coroutine.yield(first + 1)
        return second * 2
      end)

      assert.are.same({ true, 2 }, { Async.co_resume(co, 1) })
      assert.are.same({ true, 10 }, { Async.co_resume(co, 5) })
    end)

    it("returns false for a coroutine that has already finished", function()
      local co = coroutine.create(function() end)
      coroutine.resume(co)

      assert.is_false(Async.co_resume(co))
    end)

    it("logs a failed coroutine with its trace and asks for a bug report", function()
      local logged = stub(Logger, "error")
      local co = coroutine.create(function()
        error("boom", 0)
      end)

      Async.co_resume(co)

      assert.stub(logged).was.called(1)
      local message, lines, opts = unpack(logged.calls[1].vals)
      assert.is_not_nil(message:find("Error in coroutine: ", 1, true))
      assert.is_not_nil(message:find("boom", 1, true))
      assert.equal(1, lines)
      assert.same({ report = true }, opts)
    end)
  end)

  describe("co_sleep", function()
    it("starts no timer and returns when there is no coroutine", function()
      local new_timer = stub(vim.uv, "new_timer")

      assert.is_nil(Async.co_sleep(nil, 10))
      assert.stub(new_timer).was.not_called()
    end)

    it("suspends the coroutine until the timer fires, then resumes it", function()
      local started_ms, fire
      stub(vim.uv, "new_timer", function()
        return {
          start = function(_, ms, _, callback)
            started_ms, fire = ms, callback
          end,
          close = function() end,
        }
      end)
      local resumed = false
      local co = coroutine.create(function()
        Async.co_sleep(coroutine.running(), 25)
        resumed = true
      end)

      coroutine.resume(co)
      assert.is_false(resumed)
      assert.equal("suspended", coroutine.status(co))
      assert.equal(25, started_ms)

      fire()

      assert.is_true(resumed)
      assert.equal("dead", coroutine.status(co))
    end)
  end)
end)
