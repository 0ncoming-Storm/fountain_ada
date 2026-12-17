#!/usr/bin/env python3
"""Desktop viewer for the ui_sim Ada framebuffer protocol.

ui_sim sends one 1024-byte SH1107-style page frame per command
(8 pages x 128 columns, bit 0 = top row of the page). This viewer shows
the frame with square pixels and sends button presses back.

Buttons: 'a', 'b', 'c' bytes to ui_sim's stdin.
Refresh: 'r' byte to ui_sim's stdin; Ada answers with one frame.
"""

import os
import subprocess
import sys
import threading

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, GLib, Gtk  # noqa: E402

SCALE = 4
W, H = 128, 64
FRAME_BYTES = 8 * 128


class Viewer(Gtk.Application):
    def __init__(self, exe: str):
        super().__init__(application_id="org.fountain.ui_sim.Viewer")
        self.exe = exe
        self.proc = None
        self.fb = bytes(FRAME_BYTES)
        self.area = None
        self.window = None
        self.shut_down = False

    def do_activate(self):
        self.proc = subprocess.Popen(
            [self.exe],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            bufsize=0,
        )

        self.window = Gtk.ApplicationWindow(application=self)
        self.window.set_title("ui_sim")
        self.window.set_resizable(False)
        self.window.connect("close-request", self.on_close)

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        for side in ("top", "bottom", "start", "end"):
            getattr(box, f"set_margin_{side}")(16)
        self.window.set_child(box)

        self.area = Gtk.DrawingArea()
        self.area.set_content_width(W * SCALE)
        self.area.set_content_height(H * SCALE)
        self.area.set_size_request(W * SCALE, H * SCALE)
        self.area.set_halign(Gtk.Align.CENTER)
        self.area.set_valign(Gtk.Align.CENTER)
        self.area.set_draw_func(self.on_draw)
        box.append(self.area)

        buttons = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        buttons.set_homogeneous(True)
        for label, key in (("A", b"a"), ("B", b"b"), ("C", b"c")):
            btn = Gtk.Button(label=label)
            btn.connect("clicked", self.on_button, key)
            buttons.append(btn)
        box.append(buttons)

        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", self.on_key)
        self.window.add_controller(keys)
        self.window.present()

        threading.Thread(target=self.reader, daemon=True).start()
        self.send(b"r")

    def send(self, data: bytes):
        if self.proc and self.proc.stdin:
            try:
                self.proc.stdin.write(data)
            except OSError:
                pass

    def reader(self):
        out = self.proc.stdout
        while True:
            data = out.read(FRAME_BYTES)
            if not data or len(data) < FRAME_BYTES:
                break
            GLib.idle_add(self.update_frame, data)
        GLib.idle_add(self.on_eof)

    def update_frame(self, data):
        self.fb = data
        if self.area:
            self.area.queue_draw()
        return False

    def on_eof(self):
        if not self.shut_down:
            self.shut_down = True
            if self.window:
                self.window.close()
        return False

    def on_draw(self, area, cr, width, height):
        cr.set_source_rgb(0.02, 0.03, 0.05)
        cr.rectangle(0, 0, width, height)
        cr.fill()

        cr.set_source_rgb(0.88, 0.98, 1.0)
        fb = self.fb
        for page in range(8):
            base = page * 128
            for x in range(128):
                b = fb[base + x]
                if b:
                    for bit in range(8):
                        if b & (1 << bit):
                            y = page * 8 + bit
                            cr.rectangle(
                                x * SCALE, y * SCALE, SCALE, SCALE
                            )
        cr.fill()

        cr.set_source_rgb(0.35, 0.38, 0.45)
        cr.set_line_width(1)
        cr.rectangle(0.5, 0.5, width - 1, height - 1)
        cr.stroke()

    def on_button(self, btn, key):
        self.send(key)

    def on_key(self, controller, keyval, keycode, state):
        name = Gdk.keyval_name(keyval) or ""
        if name == "Escape" or name.lower() == "q":
            self.close()
            return True
        if name.lower() in ("a", "b", "c"):
            self.send(name.lower().encode())
            return True
        return False

    def on_close(self, window):
        self.shut_down = True
        p = self.proc
        self.proc = None
        if p:
            try:
                if p.stdin:
                    p.stdin.close()
            except OSError:
                pass
            try:
                p.wait(timeout=1)
            except Exception:
                p.terminate()
        return False


def main():
    crate_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    exe = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        crate_dir, "bin", "ui_sim"
    )
    app = Viewer(exe)
    return app.run([])


if __name__ == "__main__":
    raise SystemExit(main())
