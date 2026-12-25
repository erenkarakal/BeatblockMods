local ffmpeg = {}

local windows = love.system.getOS() == "Windows"

if windows then
	ffi.cdef[[
		typedef void *HANDLE;
		typedef unsigned long DWORD;
		typedef int BOOL;
		typedef struct {
			DWORD nLength;
			void *lpSecurityDescriptor;
			BOOL bInheritHandle;
		} BBR_SECURITY_ATTRIBUTES;
		typedef struct {
			HANDLE hProcess;
			HANDLE hThread;
			DWORD dwProcessId;
			DWORD dwThreadId;
		} BBR_PROCESS_INFORMATION;
		typedef struct {
			DWORD cb;
			void *lpReserved;
			void *lpDesktop;
			void *lpTitle;
			DWORD dwX;
			DWORD dwY;
			DWORD dwXSize;
			DWORD dwYSize;
			DWORD dwXCountChars;
			DWORD dwYCountChars;
			DWORD dwFillAttribute;
			DWORD dwFlags;
			unsigned short wShowWindow;
			unsigned short cbReserved2;
			void *lpReserved2;
			HANDLE hStdInput;
			HANDLE hStdOutput;
			HANDLE hStdError;
		} BBR_STARTUPINFOA;
		BOOL CreatePipe(HANDLE *hReadPipe, HANDLE *hWritePipe, BBR_SECURITY_ATTRIBUTES *attrs, DWORD size);
		BOOL SetHandleInformation(HANDLE object, DWORD mask, DWORD flags);
		HANDLE CreateFileA(const char *name, DWORD access, DWORD share, BBR_SECURITY_ATTRIBUTES *attrs, DWORD creation, DWORD flags, void *template);
		BOOL CreateProcessA(const char *app, char *cmdline, void *procAttrs, void *threadAttrs, BOOL inherit, DWORD flags, void *env, const char *cwd, BBR_STARTUPINFOA *startup, BBR_PROCESS_INFORMATION *info);
		BOOL WriteFile(HANDLE file, const void *buffer, DWORD bytes, DWORD *written, void *overlapped);
		BOOL CloseHandle(HANDLE object);
		DWORD WaitForSingleObject(HANDLE object, DWORD milliseconds);
		BOOL GetExitCodeProcess(HANDLE process, DWORD *code);
		BOOL TerminateProcess(HANDLE process, unsigned int code);
	]]
end

function ffmpeg.findOnPath()
	local path = os.getenv("PATH")
	if not path then
		return nil
	end

	local separator = windows and ";" or ":"
	local binary = windows and "ffmpeg.exe" or "ffmpeg"

	for entry in path:gmatch("[^" .. separator .. "]+") do
		if entry:sub(1, 1) == '"' and entry:sub(-1) == '"' then
			entry = entry:sub(2, -2)
		end

		entry = entry:gsub("[\\/]+$", "")

		if #entry > 0 then
			local candidate = entry .. "/" .. binary
			local handle = io.open(candidate, "rb")
			if handle then
				handle:close()
				return candidate
			end
		end
	end

	return nil
end

local function quote(value)
	if value:find('[%s"]') then
		return '"' .. value .. '"'
	end
	return value
end

local function buildCommand(binary, args)
	local parts = { quote(binary) }
	for _, arg in ipairs(args) do
		parts[#parts + 1] = quote(arg)
	end
	return table.concat(parts, " ")
end

local function windowsSpawn(binary, args, logPath)
	local kernel32 = ffi.load("kernel32")

	local attrs = ffi.new("BBR_SECURITY_ATTRIBUTES")
	attrs.nLength = ffi.sizeof(attrs) -- the API requires the struct size
	attrs.bInheritHandle = 1 -- handles created with these attrs are inheritable

	local readHandle = ffi.new("HANDLE[1]")
	local writeHandle = ffi.new("HANDLE[1]")

	if kernel32.CreatePipe(
		readHandle, -- receives the read end (the child's stdin)
		writeHandle, -- receives the write end (the game writes frames here)
		attrs, -- makes the pipe handles inheritable
		0 -- default pipe buffer size
	) == 0 then
		return nil, "could not create the stdin pipe"
	end

	-- The child needs the read end, not the write end, so clear inherit on the write end.
	kernel32.SetHandleInformation(
		writeHandle[0], -- the handle to change
		1, -- HANDLE_FLAG_INHERIT
		0 -- clear the flag
	)

	-- Both files are opened as inheritable so the child can use them for stdout and
	-- stderr. NUL is the fallback sink when the log file cannot be opened.
	local null = kernel32.CreateFileA(
		"NUL", -- device name
		0x40000000, -- GENERIC_WRITE
		3, -- FILE_SHARE_READ | FILE_SHARE_WRITE
		attrs, -- inheritable
		3, -- OPEN_EXISTING
		0, -- no flags
		nil -- no template
	)
	local logFile = kernel32.CreateFileA(
		logPath, -- log file path
		0x40000000, -- GENERIC_WRITE
		3, -- FILE_SHARE_READ | FILE_SHARE_WRITE
		attrs, -- inheritable
		2, -- CREATE_ALWAYS (create or truncate)
		0, -- no flags
		nil -- no template
	)
	if logFile == ffi.cast("HANDLE", -1) then -- INVALID_HANDLE_VALUE
		logFile = null
	end

	local startup = ffi.new("BBR_STARTUPINFOA")
	startup.cb = ffi.sizeof(startup)
	startup.dwFlags = 0x100 -- STARTF_USESTDHANDLES: use the handles below for stdio
	startup.hStdInput = readHandle[0] -- child reads frames from the pipe
	startup.hStdOutput = logFile -- child writes stdout and stderr to the log
	startup.hStdError = logFile

	local process = ffi.new("BBR_PROCESS_INFORMATION")
	local commandText = buildCommand(binary, args)
	-- CreateProcessA may modify the command line, so pass a writable buffer.
	local command = ffi.new("char[?]", #commandText + 1, commandText)

	local ok = kernel32.CreateProcessA(
		nil, -- application name; nil means take it from the command line
		command, -- command line
		nil, -- process security attributes (default)
		nil, -- thread security attributes (default)
		1, -- inherit inheritable handles, needed for the stdio handles
		0x08000000, -- CREATE_NO_WINDOW: no console window
		nil, -- environment; nil inherits the parent's
		nil, -- current directory; nil inherits the parent's
		startup, -- STARTUPINFO with the stdio handles
		process -- receives the process and thread handles
	)

	-- The child has its own copies of the inherited handles; close the parent's.
	kernel32.CloseHandle(readHandle[0])
	if null ~= logFile then
		kernel32.CloseHandle(null)
	end
	if logFile ~= ffi.cast("HANDLE", -1) then
		kernel32.CloseHandle(logFile)
	end

	if ok == 0 then
		kernel32.CloseHandle(writeHandle[0])
		return nil, "could not start ffmpeg"
	end

	local pipe = {
		writeHandle = writeHandle[0],
		process = process.hProcess,
		thread = process.hThread,
		closed = false,
	}

	function pipe:write(data)
		if self.closed then
			return false, "pipe is closed"
		end

		local total = 0
		local length = #data
		local written = ffi.new("DWORD[1]")

		while total < length do
			local chunk = data:sub(total + 1)
			-- The last argument is for overlapped I/O; nil makes the write synchronous.
			if kernel32.WriteFile(self.writeHandle, chunk, #chunk, written, nil) == 0 then
				return false, "write failed"
			end
			if written[0] == 0 then
				return false, "write stalled"
			end
			total = total + written[0]
		end

		return true
	end

	function pipe:close(waitMs)
		if self.closed then
			return 0
		end
		self.closed = true
		kernel32.CloseHandle(self.writeHandle) -- closing stdin signals EOF to ffmpeg
		-- Wait up to ten minutes by default; kill passes a shorter limit.
		kernel32.WaitForSingleObject(self.process, waitMs or 600000)

		local code = ffi.new("DWORD[1]")
		kernel32.GetExitCodeProcess(self.process, code)
		kernel32.CloseHandle(self.process)
		kernel32.CloseHandle(self.thread)

		return tonumber(code[0])
	end

	function pipe:kill()
		if self.closed then
			return
		end
		kernel32.TerminateProcess(self.process, 1)
		-- pipe:close() waits ten minutes by default. Cap the kill wait at 5 s so a
		-- stuck process cannot hang the game.
		self:close(5000)
	end

	return pipe
end

local function posixSpawn(binary, args, logPath)
	local command = buildCommand(binary, args) .. " 2> " .. quote(logPath)
	local handle, err = io.popen(command, "wb")
	if not handle then
		return nil, err or "could not start ffmpeg"
	end

	local pipe = { handle = handle, closed = false }

	function pipe:write(data)
		if self.closed then
			return false, "pipe is closed"
		end
		local ok, err = self.handle:write(data)
		if not ok then
			return false, err
		end
		return true
	end

	function pipe:close()
		if self.closed then
			return 0
		end
		self.closed = true
		local ok, _, code = self.handle:close()
		return tonumber(code) or (ok and 0 or 1)
	end

	function pipe:kill()
		if self.closed then
			return
		end
		self.closed = true
		self.handle:close()
	end

	return pipe
end

function ffmpeg.spawn(binary, args, logPath)
	if not binary then
		return nil, "ffmpeg was not found on PATH"
	end
	if windows then
		return windowsSpawn(binary, args, logPath)
	end
	return posixSpawn(binary, args, logPath)
end

return ffmpeg
