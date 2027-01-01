---@meta
-- Shapes of the values that the specs record or read back. Each class names only what a spec uses.

---One message that a spec captured from the logger or from vim.notify.
---@class kulala.test.Notice
---@field message string
---@field level integer
---@field opts? table

---One line that a health report double recorded.
---@class kulala.test.ReportLine
---@field level string
---@field message string

---One report call that the health spec recorded by kind.
---@class kulala.test.ReportCall
---@field kind string
---@field message string

---One request that the loopback server of the end-to-end level received.
---@class kulala.test.ReceivedRequest
---@field method string
---@field target string
---@field path string
---@field headers table<string, string>
---@field body string
---@field received_at? integer

---The loopback server that a test started.
---@class kulala.test.Server
---@field port integer
---@field requests kulala.test.ReceivedRequest[] every request received, in order
---@field url fun(path: string): string
---@field release fun() sends the held chunks of every chunked route
---@field stop fun()

---What the loopback server answers for one "METHOD /path" key.
---@class kulala.test.Route
---@field status integer
---@field headers? table<string, string|string[]>
---@field body? string
---@field hang? boolean the server reads the request and never answers
---@field chunks? string[] the response body, sent one chunk at a time
---@field delay_ms? integer

---One header of an exported Postman request.
---@class kulala.test.PostmanHeader
---@field key string
---@field value string

---One folder of an exported Postman collection.
---@class kulala.test.PostmanGroup
---@field name string
---@field item { request: { url: { raw: string } } }[]

---The configuration of one in-process language server that the plugin asked vim.lsp.start to run.
---@class kulala.test.ServerConfig
---@field bufnr integer
---@field name string
---@field cmd fun(dispatchers: table): vim.lsp.rpc.Client

---One recorded vim.lsp.start call.
---@class kulala.test.ServerStart
---@field config kulala.test.ServerConfig
---@field dispatchers table

---A socket double: the listener of the OAuth redirect, or the client that it accepted.
---@class kulala.test.Socket
---@field on_connection? fun(err?: string)
---@field on_read? fun(err?: string, chunk?: string)
---@field accepted? kulala.test.Socket

---One Node.js script run that a script world recorded.
---@class kulala.test.NodeRun
---@field script string

---One curl run that a script world recorded.
---@class kulala.test.CurlRun
---@field url string

---One result that a script assert helper records.
---@class kulala.test.AssertResult
---@field status boolean
