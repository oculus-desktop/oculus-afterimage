/*
 * Holding DRM master until the next compositor is about to need it keeps the kernel from restoring the framebuffer
 * console in between (that restore is skipped while anything is master). The user's compositor is told apart from the
 * greeter's by who runs it.
 */
namespace Afterimage {
    public class Watch : Object {
        /** True when a process called gala runs as somebody other than root or greetd */
        public static bool user_compositor_running (uint32 greetd_uid) {
            try {
                var dir = Dir.open ("/proc");
                string? name;
                while ((name = dir.read_name ()) != null) {
                    if (name[0] < '0' || name[0] > '9') {
                        continue;
                    }

                    string comm;
                    try {
                        FileUtils.get_contents ("/proc/%s/comm".printf (name), out comm);
                    } catch (Error e) {
                        continue;
                    }

                    if (comm.strip () != "gala") {
                        continue;
                    }

                    Posix.Stat info;
                    if (Posix.stat ("/proc/%s".printf (name), out info) == 0 && info.st_uid != 0 && info.st_uid != greetd_uid) {
                        return true;
                    }
                }
            } catch (Error e) {
                return false;
            }

            return false;
        }
    }
}
