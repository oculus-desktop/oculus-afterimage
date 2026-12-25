/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/* The handoff and the boot splash against the fake hardware in fake-hardware.c */

extern int fake_master_free;
extern int fake_master_held;
extern int fake_crtcs_shown;
extern int fake_terminal_mode;

string root;

void put (string path, string text) {
    var full = root + path;
    DirUtils.create_with_parents (Path.get_dirname (full), 0700);
    try {
        FileUtils.set_contents (full, text);
    } catch (Error e) {
        error ("%s", e.message);
    }
}

/* Reads by its place under the fake root */
string contents (string path) {
    var full = root + path;
    string text;
    try {
        FileUtils.get_contents (full, out text);
    } catch (Error e) {
        return "";
    }

    return text.strip ();
}

void program (string name, string script) {
    put ("/bin/" + name, "#!/bin/sh\n" + script + "\n");
    FileUtils.chmod (root + "/bin/" + name, 0700);
}

bool exists (string path) {
    return FileUtils.test (root + path, FileTest.EXISTS);
}

delegate bool Condition ();

void wait_for (Condition condition) {
    var deadline = get_monotonic_time () + 5 * TimeSpan.SECOND;
    while (!condition ()) {
        assert (get_monotonic_time () < deadline);
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }
}

void red_frame (string path, int width, int height) {
    var surface = new Cairo.ImageSurface (Cairo.Format.RGB24, width, height);
    var context = new Cairo.Context (surface);
    context.set_source_rgb (1, 0, 0);
    context.paint ();
    assert (surface.write_to_png (path) == Cairo.Status.SUCCESS);
}

const string CONSOLE = "/sys/class/vtconsole/vtcon1/bind";
const string DUMMY = "/sys/class/vtconsole/vtcon0/bind";

void test_requests () {
    var service = new Afterimage.Service (root + "/run");
    var finished = 0;
    service.finished.connect (() => finished++);

    /* Only the greeter or root may put a picture up, and only people or root take it down */
    assert (service.handle ("hold", 1001) == "failed: not allowed");
    assert (service.handle ("release", 500) == "failed: not allowed");
    assert (service.handle ("dance", 0) == "failed: unknown request");
    assert (service.handle ("hold\n", 967) == "failed: no frames");

    put ("/run/frame-0x0.png", "not a picture");
    assert (service.handle ("hold", 0) == "failed: no display could be held");
    assert (contents (CONSOLE) == "1");

    /* Releasing with nothing held still tidies up */
    assert (service.handle ("release", 1001) == "released");
    assert (finished == 1 && !exists ("/run/frame-0x0.png"));
}

void test_shown_ends_the_splash () {
    var service = new Afterimage.Service (root + "/run");
    var finished = false;
    service.finished.connect (() => finished = true);
    assert (service.handle ("shown", 989) == "ok");
    wait_for (() => contents ("/systemctl.log") == "--no-block start oculus-splash-quit.service");
    wait_for (() => finished);
}

void test_handoff () {
    put ("/dev/dri/card0", "");
    var service = new Afterimage.Service (root + "/run");
    var finished = false;
    service.finished.connect (() => finished = true);

    /* A picture of another shape is stretched to the screen */
    red_frame (root + "/run/frame-0x0.png", 16, 16);
    fake_master_free = 0;
    assert (service.handle ("hold", 967) == "ready");
    assert (service.handle ("hold", 967) == "ready");

    /* The console lets go, the terminal stays graphical and the buffer is red */
    assert (contents (CONSOLE) == "0" && contents (DUMMY) == "1");
    assert (fake_terminal_mode == 1);
    uint8[] pixels;
    try {
        FileUtils.get_data (root + "/dev/dri/card0", out pixels);
    } catch (Error e) {
        error ("%s", e.message);
    }

    assert (pixels.length == 8 * 4 * 4 && pixels[0] == 0 && pixels[1] == 0 && pixels[2] == 255);
    assert (pixels[(2 * 8 + 4) * 4 + 2] == 255);

    /* Nothing goes on screen while the greeter's compositor has the display */
    for (var i = 0; i < 20; i++) {
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }

    assert (fake_crtcs_shown == 0);
    fake_master_free = 1;
    wait_for (() => fake_crtcs_shown == 1);
    assert (fake_master_held == 1);

    /* The greeter's own gala is not the one being waited for; a person's is */
    put ("/proc/100/comm", "gala\n");
    put ("/proc/100/uid", "967");
    for (var i = 0; i < 20; i++) {
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }

    assert (fake_master_held == 1);
    put ("/proc/200/comm", "gala\n");
    put ("/proc/200/uid", "1001");
    wait_for (() => fake_master_held == 0);

    assert (service.handle ("release", 1001) == "released");
    assert (finished && contents (CONSOLE) == "1" && !exists ("/run/frame-0x0.png"));
    /* The session owns the terminal by then */
    assert (fake_terminal_mode == 1);
}

void test_timed_out_release () {
    var service = new Afterimage.Service (root + "/run");
    red_frame (root + "/run/frame-0x0.png", 8, 4);
    assert (service.handle ("hold", 0) == "ready");
    service.release (true);
    assert (fake_terminal_mode == 0 && contents (CONSOLE) == "1");
}

void test_rebind_all () {
    put (CONSOLE, "0");
    put (DUMMY, "0");
    Afterimage.Console.rebind_all ();
    assert (contents (CONSOLE) == "1" && contents (DUMMY) == "0");
}

void test_splash_snapshot () {
    put ("/run/boot-1x1-0.png", "left over");
    /* No splash: only the leftovers go */
    program ("plymouth", "exit 1");
    assert (Afterimage.Snapshot.from_splash (root + "/run") == 0);
    assert (!exists ("/run/boot-1x1-0.png"));

    program ("plymouth", "[ \"$1\" = --ping ]");
    assert (Afterimage.Snapshot.from_splash (root + "/run") == 1);

    /* The splash is on the screen: a blue one */
    var screen = new uint8[8 * 4 * 4];
    for (var i = 0; i < screen.length; i += 4) {
        screen[i] = 255;
    }

    try {
        FileUtils.set_data (root + "/dev/dri/card0", screen);
    } catch (Error e) {
        error ("%s", e.message);
    }

    program ("plymouth", "exit 0");
    assert (Afterimage.Snapshot.from_splash (root + "/run") == 0);
    var kept = new Cairo.ImageSurface.from_png (root + "/run/boot-8x4-0.png");
    assert (kept.status () == Cairo.Status.SUCCESS && kept.get_width () == 8 && kept.get_height () == 4);
    unowned uint8[] data = kept.get_data ();
    assert (data[0] == 255 && data[1] == 0 && data[2] == 0);
}

int main (string[] args) {
    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);

    try {
        root = DirUtils.make_tmp ("afterimage-XXXXXX");
    } catch (Error e) {
        error ("%s", e.message);
    }

    Environment.set_variable ("FAKE_ROOT", root, true);
    Environment.set_variable ("PATH", root + "/bin:" + Environment.get_variable ("PATH"), true);
    program ("systemctl", "echo \"$@\" > " + root + "/systemctl.log");
    put (CONSOLE, "1");
    put ("/sys/class/vtconsole/vtcon1/name", "(M) frame buffer device\n");
    put (DUMMY, "1");
    put ("/sys/class/vtconsole/vtcon0/name", "(S) dummy device\n");
    put ("/sys/class/tty/tty0/active", "tty2\n");
    put ("/dev/tty2", "");
    DirUtils.create (root + "/run", 0700);

    Test.add_func ("/afterimage/requests", test_requests);
    Test.add_func ("/afterimage/shown", test_shown_ends_the_splash);
    Test.add_func ("/afterimage/handoff", test_handoff);
    Test.add_func ("/afterimage/timed-out", test_timed_out_release);
    Test.add_func ("/afterimage/rebind-all", test_rebind_all);
    Test.add_func ("/afterimage/splash", test_splash_snapshot);
    return Test.run ();
}
