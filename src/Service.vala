/*
 * The protocol is one line per connection.
 *
 *   hold      From the greeter's compositor, once it has written /run/oculus-afterimage/frame-<x>x<y>.png for each
 *             monitor and while it still owns the display. Paints them into the framebuffer and answers "ready", or
 *             "failed: <why>" (then nothing has changed, and the login goes on as it always did).
 *   release   From the user's compositor once it shows the same frame itself. Hands the console back.
 *
 * Whatever happens, the console comes back after TIMEOUT seconds.
 */
namespace Afterimage {
    public const string FRAME_DIRECTORY = "/run/oculus-afterimage";
    private const uint TIMEOUT = 30;

    public class Service : Object {
        private string frame_directory;
        private Scanout scanout = new Scanout ();
        private Console console = new Console ();
        private bool holding = false;
        private uint timeout_id = 0;
        public signal void finished ();

        public Service (string frame_directory) {
            this.frame_directory = frame_directory;
        }

        /** A line from a client, and who sent it */
        public string handle (string request, uint32 uid) {
            switch (request.strip ()) {
                case "hold":
                    // The greeter runs as greetd: nobody else gets to put a picture on the screen
                    if (uid != 0 && uid != greetd_uid ()) {
                        return "failed: not allowed";
                    }

                    return hold ();
                case "release":
                    // A person's session, or root
                    if (uid != 0 && uid < 1000) {
                        return "failed: not allowed";
                    }

                    release ();
                    return "released";
                default:
                    return "failed: unknown request";
            }
        }

        private static uint32 greetd_uid () {
            unowned var entry = Posix.getpwnam ("greetd");
            return entry != null ? (uint32) entry.pw_uid : uint32.MAX;
        }

        public string hold () {
            if (holding) {
                return "ready";
            }

            var frames = Painter.find_frames (frame_directory);
            if (frames.length == 0) {
                return "failed: no frames";
            }

            if (scanout.prepare (frames) == 0) {
                return "failed: no display could be held";
            }

            // Before the compositor lets go: the console must not take the screen back in between
            console.unbind ();
            holding = true;
            timeout_id = Timeout.add_seconds (TIMEOUT, () => {
                timeout_id = 0;
                release ();
                return Source.REMOVE;
            });
            return "ready";
        }

        public void release () {
            if (timeout_id != 0) {
                Source.remove (timeout_id);
                timeout_id = 0;
            }

            if (holding) {
                holding = false;
                scanout.release ();
            }

            // The next compositor owns the display by now, so the console coming back is not seen
            console.rebind ();

            // The directory belongs to greetd, who is gone by now; the frames are only for this one handoff
            try {
                var dir = Dir.open (frame_directory);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    if (name.has_prefix ("frame-")) {
                        FileUtils.unlink (Path.build_filename (frame_directory, name));
                    }
                }
            } catch (Error e) {
                // Nothing to remove
            }

            finished ();
        }
    }
}
