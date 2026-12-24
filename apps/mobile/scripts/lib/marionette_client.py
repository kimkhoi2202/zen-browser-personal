"""Minimal Marionette (WebDriver-over-TCP) client, standard library only.

Used by the Zen (PiP Preview) integration tests to run privileged chrome JS in
the preview browser. The preview only listens for Marionette when it is
launched with --marionette by launch-preview.sh; normal launches never do.
"""

import json
import socket
import time


class MarionetteError(Exception):
    pass


class Marionette:
    def __init__(self, host="127.0.0.1", port=2828, timeout=60.0):
        self.host = host
        self.port = port
        self.timeout = timeout
        self.sock = None
        self.message_id = 0
        self.buffer = b""

    def connect(self, wait=60.0):
        deadline = time.time() + wait
        last_error = None
        while time.time() < deadline:
            try:
                self.sock = socket.create_connection((self.host, self.port), timeout=5)
                self.sock.settimeout(self.timeout)
                self._read_packet()  # server hello
                return self
            except OSError as e:
                last_error = e
                time.sleep(0.5)
        raise MarionetteError(f"could not connect to Marionette on {self.port}: {last_error}")

    def close(self):
        if self.sock:
            try:
                self.sock.close()
            finally:
                self.sock = None

    def _read_packet(self):
        while b":" not in self.buffer:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise MarionetteError("connection closed")
            self.buffer += chunk
        length, rest = self.buffer.split(b":", 1)
        length = int(length)
        while len(rest) < length:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise MarionetteError("connection closed")
            rest += chunk
        packet, self.buffer = rest[:length], rest[length:]
        return json.loads(packet.decode("utf-8"))

    def send(self, command, params=None):
        self.message_id += 1
        payload = json.dumps([0, self.message_id, command, params or {}]).encode("utf-8")
        self.sock.sendall(str(len(payload)).encode("ascii") + b":" + payload)
        while True:
            message = self._read_packet()
            if isinstance(message, list) and len(message) == 4 and message[1] == self.message_id:
                _, _, error, result = message
                if error:
                    raise MarionetteError(f"{command}: {error.get('error')}: {error.get('message')}")
                return result

    def start_session(self):
        return self.send("WebDriver:NewSession", {"capabilities": {"alwaysMatch": {}}})

    def set_context(self, context):
        self.send("Marionette:SetContext", {"value": context})

    def execute(self, script, args=None, sandbox=None):
        params = {"script": script, "args": args or []}
        if sandbox:
            params["sandbox"] = sandbox
        result = self.send("WebDriver:ExecuteScript", params)
        return result.get("value") if isinstance(result, dict) else result

    def execute_async(self, script, args=None, timeout_ms=30000):
        self.send("WebDriver:SetTimeouts", {"script": timeout_ms})
        result = self.send("WebDriver:ExecuteAsyncScript", {"script": script, "args": args or []})
        return result.get("value") if isinstance(result, dict) else result

    def chrome(self, script, args=None):
        """Runs `script` in the browser window's chrome scope."""
        self.set_context("chrome")
        return self.execute(script, args)

    def chrome_async(self, script, args=None, timeout_ms=30000):
        self.set_context("chrome")
        return self.execute_async(script, args, timeout_ms)

    def quit(self):
        try:
            self.send("Marionette:Quit", {"flags": ["eForceQuit"]})
        except Exception:
            pass
        self.close()
