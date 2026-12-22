/*
 * The text console (fbcon) puts itself back on the screen when nobody is the display's master: the kernel's framebuffer
 * device takes it over again and shows the console, even over a frame that is being held. So while a frame is held the
 * console is unbound from the framebuffer, and bound again once the next compositor owns the display.
 */
namespace Afterimage {
    public class Console : Object {
        private const string DIRECTORY = "/sys/class/vtconsole";
        private string[] unbound = {};
        private int vt = -1;
        private uint vt_poll = 0;

        /** Stops the console drawing on the framebuffer. False when there is none to stop. */
        public bool unbind () {
            if (unbound.length > 0) {
                return true;
            }

            foreach (var path in framebuffer_consoles ()) {
                if (read_text (Path.build_filename (path, "bind")) != "1") {
                    continue;
                }

                if (write_text (Path.build_filename (path, "bind"), "0")) {
                    unbound += path;
                }
            }

            return unbound.length > 0;
        }

        /**
         * Keeps the virtual terminal in graphics mode: while it is, the console refuses font changes, and
         * systemd-vconsole-setup, which runs when the greeter's session ends, is what makes the kernel take the console
         * over, and so draw it, when it was not drawing yet. logind puts the terminal back to text at that same moment,
         * so it is set again until the session's compositor is up.
         */
        public void hold_terminal () {
            if (vt >= 0) {
                return;
            }

            var active = read_text ("/sys/class/tty/tty0/active");
            vt = Posix.open ("/dev/" + (active != "" ? active : "tty1"), Posix.O_RDWR | Posix.O_NOCTTY);
            if (vt < 0) {
                return;
            }

            set_graphics ();
            vt_poll = Timeout.add (10, () => {
                set_graphics ();
                return Source.CONTINUE;
            });
        }

        private void set_graphics () {
            // KDSETMODE, KD_GRAPHICS
            Posix.ioctl (vt, 0x4B3A, 1);
        }

        /** Lets go of the terminal; back_to_text when no session took it over */
        public void release_terminal (bool back_to_text) {
            if (vt_poll != 0) {
                Source.remove (vt_poll);
                vt_poll = 0;
            }

            if (vt >= 0) {
                if (back_to_text) {
                    // KD_TEXT
                    Posix.ioctl (vt, 0x4B3A, 0);
                }

                Posix.close (vt);
                vt = -1;
            }
        }

        /** Gives the console back what it was given up */
        public void rebind () {
            foreach (var path in unbound) {
                write_text (Path.build_filename (path, "bind"), "1");
            }

            unbound = {};
        }

        /** For when this program died with the console unbound: binds every framebuffer console that is not */
        public static void rebind_all () {
            foreach (var path in framebuffer_consoles ()) {
                if (read_text (Path.build_filename (path, "bind")) == "0") {
                    write_text (Path.build_filename (path, "bind"), "1");
                }
            }
        }

        private static string[] framebuffer_consoles () {
            string[] found = {};
            try {
                var dir = Dir.open (DIRECTORY);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    var path = Path.build_filename (DIRECTORY, name);
                    // "(M) frame buffer device"; the other one is the dummy console that holds the place of none
                    if (read_text (Path.build_filename (path, "name")).contains ("frame buffer")) {
                        found += path;
                    }
                }
            } catch (Error e) {
                // No virtual consoles in this kernel
            }

            return found;
        }

        private static string read_text (string path) {
            string text;
            try {
                FileUtils.get_contents (path, out text);
            } catch (Error e) {
                return "";
            }

            return text.strip ();
        }

        private static bool write_text (string path, string text) {
            var fd = Posix.open (path, Posix.O_WRONLY);
            if (fd < 0) {
                warning ("Cannot write %s: %s", path, Posix.strerror (Posix.errno));
                return false;
            }

            var written = Posix.write (fd, text, text.length);
            Posix.close (fd);
            return written == text.length;
        }
    }
}
