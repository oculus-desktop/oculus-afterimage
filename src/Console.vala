/*
 * The text console (fbcon) puts itself back on the screen when nobody is the display's master: the kernel's framebuffer
 * device takes it over again and shows the console, even over a frame that is being held. So while a frame is held the
 * console is unbound from the framebuffer, and bound again once the next compositor owns the display.
 */
namespace Afterimage {
    public class Console : Object {
        private const string DIRECTORY = "/sys/class/vtconsole";
        private string[] unbound = {};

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
