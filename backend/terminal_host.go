package main

// Python's standard-library PTY works on both supported host systems (macOS and
// Linux). This keeps the backend build free of native/cgo terminal dependencies.
// The child is only the Codex TUI connected to the existing shared daemon.
const terminalHostScript = `
import base64, errno, fcntl, json, os, pty, select, signal, struct, sys, termios, time
binary, remote, thread, cols, rows = sys.argv[1:]
def size(fd, cols, rows):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', int(rows), int(cols), 0, 0))
pid, master = pty.fork()
if pid == 0:
    try:
        size(0, cols, rows)
        os.execvpe(binary, [binary, 'resume', '--remote', remote, '--', thread], os.environ)
    except Exception:
        os._exit(127)
os.set_blocking(master, False)
pending = bytearray()
commands = bytearray()
status = None
def emit(value):
    sys.stdout.write(json.dumps(value) + '\n')
    sys.stdout.flush()
try:
    while True:
        ready, writable, _ = select.select([0, master], [master] if pending else [], [], 1)
        if master in ready:
            try:
                data = os.read(master, 16384)
            except OSError as error:
                if error.errno == errno.EIO: break
                if error.errno not in (errno.EAGAIN, errno.EWOULDBLOCK): raise
                data = None
            if data == b'': break
            if data: emit({'data': base64.b64encode(data).decode('ascii')})
        if 0 in ready:
            data = os.read(0, 65536)
            if not data: break
            commands.extend(data)
            if len(commands) > 1024 * 1024: raise ValueError('terminal input too large')
            while b'\n' in commands:
                line, _, commands = commands.partition(b'\n')
                command = json.loads(line)
                if 'data' in command:
                    pending.extend(base64.b64decode(command['data'], validate=True))
                    if len(pending) > 256 * 1024: raise ValueError('terminal input queue full')
                if 'cols' in command: size(master, command['cols'], command['rows'])
        if master in writable and pending:
            try:
                count = os.write(master, pending[:4096])
                del pending[:count]
            except BlockingIOError: pass
        ended, value = os.waitpid(pid, os.WNOHANG)
        if ended:
            status = value
            # Drain the final TUI screen before publishing the exit status.
            while True:
                try:
                    data = os.read(master, 16384)
                    if not data: break
                    emit({'data': base64.b64encode(data).decode('ascii')})
                except OSError: break
            break
finally:
    os.close(master)
    if status is None:
        try: os.kill(pid, signal.SIGHUP)
        except ProcessLookupError: pass
        for _ in range(30):
            ended, value = os.waitpid(pid, os.WNOHANG)
            if ended:
                status = value
                break
            time.sleep(0.1)
        if status is None:
            try: os.kill(pid, signal.SIGKILL)
            except ProcessLookupError: pass
            _, status = os.waitpid(pid, 0)
    code = os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128 + os.WTERMSIG(status)
    emit({'exit': code})
`
