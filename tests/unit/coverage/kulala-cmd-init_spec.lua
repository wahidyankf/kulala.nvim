-- Unit coverage for lua/kulala/cmd/init.lua: the task queue that runs the requests of a document one after another. A
-- task runs in a scheduled callback; the test waits on the editor loop with vim.wait, and no real time passes.
local CONFIG = require("kulala.config")
local Cmd = require("kulala.cmd")
local D = require("unit.behaviours.doubles")
local Doc = require("kulala.parser.document")
local Globals = require("kulala.globals")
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
    assert.is_true(
      vim.wait(5000, function()
        return Cmd.queue.done == 1
      end, 10),
      "the queued task did not finish"
    )

    assert.is_same({ "task", "callback" }, order)
    assert.is_same(1, Cmd.queue.done)
  end)

  it("reports the queue idle when run_next finds no task left", function()
    Cmd.queue:add(nil, function() end)

    Cmd.queue:run_next()
    assert.is_true(
      vim.wait(5000, function()
        return Cmd.queue.done == 1
      end, 10),
      "the queued task did not finish"
    )
    Cmd.queue:run_next()

    assert.is_same("idle", Cmd.queue.status)
  end)

  it("logs an error with the failure of a task, and clears the queue", function()
    local log_error = stub(Logger, "error")
    Cmd.queue:add(nil, function()
      error("request exploded", 0)
    end)
    Cmd.queue:add(nil, function() end)

    Cmd.queue:run_next()
    assert.is_true(
      vim.wait(5000, function()
        return log_error.calls[1] ~= nil
      end, 10),
      "the task failure was not logged"
    )

    local message = log_error.calls[1].vals[1]
    assert.is_truthy(message:find("Errors running a scheduled task", 1, true), message)
    assert.is_truthy(message:find("request exploded", 1, true), message)
    assert.is_same(0, #Cmd.queue.tasks)
  end)
end)

describe("request run through the queue", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    Cmd.queue:reset()
  end)

  after_each(function()
    Cmd.queue:reset()
    snapshot:revert()
    D.reset()
  end)

  it("runs the request that follows one whose before_request hook stops it", function()
    CONFIG.get().before_request = function(request)
      return request.url ~= "https://api.test/blocked"
    end

    local run = D.run { "GET https://api.test/blocked", "", "###", "", "GET https://api.test/ok" }

    assert.is_same(1, #run.sent)
    assert.is_same("https://api.test/ok", D.url_of(run.sent[1]))
  end)

  it("ends the wait of an unbuffered request on the Established connection line that curl 8 prints", function()
    D.files[Globals.BODY_FILE] = "Body 1"
    local job
    rawset(vim, "system", function(cmd, opts, on_exit)
      job = { cmd = cmd, opts = opts, on_exit = on_exit }
      return {
        wait = function()
          return { code = 0 }
        end,
      }
    end)
    local calls = {}

    Cmd.run_parser(Doc.get_document { "# @accept chunked", "GET https://api.test/chunked" }, 0, function(success)
      table.insert(calls, { success = success })
    end)
    assert.is_true(
      vim.wait(5000, function()
        return job ~= nil
      end, 10),
      "the job was not started"
    )
    job.opts.stderr(nil, "* Established connection to api.test port 443\n")
    assert.is_true(
      vim.wait(5000, function()
        return #calls >= 1
      end, 10),
      "the parser did not call back"
    )

    assert.is_same(1, #calls)
    assert.is_nil(calls[1].success)
  end)
end)
