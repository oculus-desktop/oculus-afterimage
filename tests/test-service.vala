/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/* The handoff and the boot splash against the fake hardware in fake-hardware.c */

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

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
        assert_cmpint64 (get_monotonic_time (), CompareOperator.LT, deadline);
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }
}

void red_frame (string path, int width, int height) {
    var surface = new Cairo.ImageSurface (Cairo.Format.RGB24, width, height);
    var context = new Cairo.Context (surface);
    context.set_source_rgb (1, 0, 0);
    context.paint ();
    assert_cmpint (surface.write_to_png (path), CompareOperator.EQ, Cairo.Status.SUCCESS);
}

const string CONSOLE = "/sys/class/vtconsole/vtcon1/bind";
const string DUMMY = "/sys/class/vtconsole/vtcon0/bind";

void test_requests () {
    var service = new Afterimage.Service (root + "/run");
    var finished = 0;
    service.finished.connect (() => finished++);

    /* Only the greeter or root may put a picture up, and only people or root take it down */
    assert_cmpstr (service.handle ("hold", 1001), CompareOperator.EQ, "failed: not allowed");
    assert_cmpstr (service.handle ("release", 500), CompareOperator.EQ, "failed: not allowed");
    assert_cmpstr (service.handle ("dance", 0), CompareOperator.EQ, "failed: unknown request");
    assert_cmpstr (service.handle ("hold\n", 967), CompareOperator.EQ, "failed: no frames");

    put ("/run/frame-0x0.png", "not a picture");
    assert_cmpstr (service.handle ("hold", 0), CompareOperator.EQ, "failed: no display could be held");
    assert_cmpstr (contents (CONSOLE), CompareOperator.EQ, "1");

    /* Releasing with nothing held still tidies up */
    assert_cmpstr (service.handle ("release", 1001), CompareOperator.EQ, "released");
    assert_cmpint (finished, CompareOperator.EQ, 1);
    assert_false (exists ("/run/frame-0x0.png"));
}

void test_shown_ends_the_splash () {
    var service = new Afterimage.Service (root + "/run");
    var finished = false;
    service.finished.connect (() => finished = true);
    assert_cmpstr (service.handle ("shown", 989), CompareOperator.EQ, "ok");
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
    assert_cmpstr (service.handle ("hold", 967), CompareOperator.EQ, "ready");
    assert_cmpstr (service.handle ("hold", 967), CompareOperator.EQ, "ready");

    /* The console lets go, the terminal stays graphical and the buffer is red */
    assert_cmpstr (contents (CONSOLE), CompareOperator.EQ, "0");
    assert_cmpstr (contents (DUMMY), CompareOperator.EQ, "1");
    assert_cmpint (fake_terminal_mode, CompareOperator.EQ, 1);
    uint8[] pixels;
    try {
        FileUtils.get_data (root + "/dev/dri/card0", out pixels);
    } catch (Error e) {
        error ("%s", e.message);
    }

    assert_cmpint (pixels.length, CompareOperator.EQ, 8 * 4 * 4);
    assert_cmpint (pixels[0], CompareOperator.EQ, 0);
    assert_cmpint (pixels[1], CompareOperator.EQ, 0);
    assert_cmpint (pixels[2], CompareOperator.EQ, 255);
    assert_cmpint (pixels[(2 * 8 + 4) * 4 + 2], CompareOperator.EQ, 255);

    /* Nothing goes on screen while the greeter's compositor has the display */
    for (var i = 0; i < 20; i++) {
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }

    assert_cmpint (fake_crtcs_shown, CompareOperator.EQ, 0);
    fake_master_free = 1;
    wait_for (() => fake_crtcs_shown == 1);
    assert_cmpint (fake_master_held, CompareOperator.EQ, 1);

    /* The greeter's own gala is not the one being waited for; a person's is */
    put ("/proc/100/comm", "gala\n");
    put ("/proc/100/uid", "967");
    for (var i = 0; i < 20; i++) {
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }

    assert_cmpint (fake_master_held, CompareOperator.EQ, 1);
    put ("/proc/200/comm", "gala\n");
    put ("/proc/200/uid", "1001");
    wait_for (() => fake_master_held == 0);

    assert_cmpstr (service.handle ("release", 1001), CompareOperator.EQ, "released");
    assert_true (finished);
    assert_cmpstr (contents (CONSOLE), CompareOperator.EQ, "1");
    assert_false (exists ("/run/frame-0x0.png"));
    /* The session owns the terminal by then */
    assert_cmpint (fake_terminal_mode, CompareOperator.EQ, 1);
}

void test_timed_out_release () {
    var service = new Afterimage.Service (root + "/run");
    put ("/dev/dri/card0", "");
    red_frame (root + "/run/frame-0x0.png", 8, 4);
    assert_cmpstr (service.handle ("hold", 0), CompareOperator.EQ, "ready");
    service.release (true);
    assert_cmpint (fake_terminal_mode, CompareOperator.EQ, 0);
    assert_cmpstr (contents (CONSOLE), CompareOperator.EQ, "1");
}

void test_rebind_all () {
    put (CONSOLE, "0");
    put (DUMMY, "0");
    Afterimage.Console.rebind_all ();
    assert_cmpstr (contents (CONSOLE), CompareOperator.EQ, "1");
    assert_cmpstr (contents (DUMMY), CompareOperator.EQ, "0");
}

void test_splash_snapshot () {
    put ("/run/boot-1x1-0.png", "left over");
    /* No splash: only the leftovers go */
    program ("plymouth", "exit 1");
    assert_cmpint (Afterimage.Snapshot.from_splash (root + "/run"), CompareOperator.EQ, 0);
    assert_false (exists ("/run/boot-1x1-0.png"));

    program ("plymouth", "[ \"$1\" = --ping ]");
    assert_cmpint (Afterimage.Snapshot.from_splash (root + "/run"), CompareOperator.EQ, 1);

    /* The splash is on the screen: a blue one */
    put ("/dev/dri/card0", "");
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
    assert_cmpint (Afterimage.Snapshot.from_splash (root + "/run"), CompareOperator.EQ, 0);
    var kept = new Cairo.ImageSurface.from_png (root + "/run/boot-8x4-0.png");
    assert_cmpint (kept.status (), CompareOperator.EQ, Cairo.Status.SUCCESS);
    assert_cmpint (kept.get_width (), CompareOperator.EQ, 8);
    assert_cmpint (kept.get_height (), CompareOperator.EQ, 4);
    unowned uint8[] data = kept.get_data ();
    assert_cmpint (data[0], CompareOperator.EQ, 255);
    assert_cmpint (data[1], CompareOperator.EQ, 0);
    assert_cmpint (data[2], CompareOperator.EQ, 0);
}

void remove_tree (string path) {
    if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
        try {
            var dir = Dir.open (path);
            unowned string? name;
            while ((name = dir.read_name ()) != null) {
                remove_tree (Path.build_filename (path, name));
            }
        } catch (FileError e) {
            error ("%s", e.message);
        }
    }
    FileUtils.remove (path);
}

string original_path;

/* The fixture of every case: a fake root of its own, with a console on a second terminal, and nothing done yet to the
 * fake hardware */
void root_up () {
    try {
        root = DirUtils.make_tmp ("afterimage-XXXXXX");
    } catch (Error e) {
        error ("%s", e.message);
    }

    fake_master_free = 0;
    fake_master_held = 0;
    fake_crtcs_shown = 0;
    fake_terminal_mode = -1;
    Environment.set_variable ("FAKE_ROOT", root, true);
    Environment.set_variable ("PATH", root + "/bin:" + original_path, true);
    program ("systemctl", "echo \"$@\" > " + root + "/systemctl.log");
    put (CONSOLE, "1");
    put ("/sys/class/vtconsole/vtcon1/name", "(M) frame buffer device\n");
    put (DUMMY, "1");
    put ("/sys/class/vtconsole/vtcon0/name", "(S) dummy device\n");
    put ("/sys/class/tty/tty0/active", "tty2\n");
    put ("/dev/tty2", "");
    DirUtils.create (root + "/run", 0700);
}

void root_down () {
    var finished = root;
    Environment.unset_variable ("FAKE_ROOT");
    Environment.set_variable ("PATH", original_path, true);
    remove_tree (finished);
}

void add_case (TestSuite suite, string name, owned TestFixtureFunc test) {
    suite.add (new TestCase (name, root_up, (owned) test, root_down));
}

int main (string[] args) {
    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);

    original_path = Environment.get_variable ("PATH");
    var suite = new TestSuite ("afterimage");
    add_case (suite, "requests", test_requests);
    add_case (suite, "shown", test_shown_ends_the_splash);
    add_case (suite, "handoff", test_handoff);
    add_case (suite, "timed-out", test_timed_out_release);
    add_case (suite, "rebind-all", test_rebind_all);
    add_case (suite, "splash", test_splash_snapshot);
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
