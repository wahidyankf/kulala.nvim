-- Unit coverage for lua/kulala/cmd/init.lua: the task queue that runs the requests of a document one after another. A
-- task runs in a scheduled callback; the test waits on the editor loop with vim.wait, and no real time passes.
local Cmd = require("kulala.cmd")
local Logger = require("kulala.logger")

describe("request queue", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    Cmd.queue:reset()
  end)

  after_each(function()
    Cmd.queue:reset()
    snapshot:revert()
  end)

  it("runs a task and then its callback, and counts the task as done", function()
    local order = {}
    Cmd.queue:add(
      nil,
      function()
        table.insert(order, "task")
      end,
      nil,
      function()
        table.insert(order, "callback")
      end
    )

    Cmd.queue:run_next()
    vim.wait(200, function()
      return Cmd.queue.done == 1
    end)

    assert.is_same({ "task", "callback" }, order)
    assert.is_same(1, Cmd.queue.done)
  end)

  it("logs an error with the failure of a task, and clears the queue", function()
    local log_error = stub(Logger, "error")
    Cmd.queue:add(nil, function()
      error("request exploded", 0)
    end)
    Cmd.queue:add(nil, function() end)

    Cmd.queue:run_next()
    vim.wait(200, function()
      return log_error.calls[1] ~= nil
    end)

    local message = log_error.calls[1].vals[1]
    assert.is_truthy(message:find("Errors running a scheduled task", 1, true), message)
    assert.is_truthy(message:find("request exploded", 1, true), message)
    assert.is_same(0, #Cmd.queue.tasks)
  end)
end)
