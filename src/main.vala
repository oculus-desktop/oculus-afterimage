/*
 * oculus-afterimage keeps the last frame of the greeter on the screen while the user's session starts, so the console
 * never shows between the two compositors (docs/adr/0035-afterimage.md). It runs as a socket-activated service.
 *
 *   oculus-afterimage                        serve the socket that systemd passes in
 *   oculus-afterimage --paint FILE ...       hold the picture on every active output once the compositor lets go,
 *                                            until a line arrives on stdin (tests/hardware-spike.sh)
 *   oculus-afterimage --rebind-console       give the console back, for when the service died holding it
 *   oculus-afterimage --from-splash          before the greeter starts: have Plymouth let go of the display and keep a
 *                                            copy of what it shows, for the greeter's compositor to start with
 */
int main (string[] args) {
    if (args.length == 2 && args[1] == "--rebind-console") {
        Afterimage.Console.rebind_all ();
        return 0;
    }

    if (args.length == 2 && args[1] == "--from-splash") {
        return Afterimage.Snapshot.from_splash (Afterimage.FRAME_DIRECTORY);
    }

    if (args.length >= 3 && args[1] == "--paint") {
        return Afterimage.try_paint (args[2:args.length]);
    }

    var loop = new MainLoop ();
    var service = new Afterimage.Service (Afterimage.FRAME_DIRECTORY);
    service.finished.connect (() => loop.quit ());

    if (Environment.get_variable ("LISTEN_FDS") != "1") {
        printerr ("oculus-afterimage is started by oculus-afterimage.socket\n");
        return 2;
    }

    try {
        // Descriptor 3 is the first one systemd passes
        var socket = new Socket.from_fd (3);
        var listener = new SocketListener ();
        listener.add_socket (socket, null);
        Afterimage.accept.begin (listener, service);
    } catch (Error e) {
        printerr ("Cannot serve the socket: %s\n", e.message);
        return 1;
    }

    loop.run ();
    return 0;
}

namespace Afterimage {
    private async void accept (SocketListener listener, Service service) {
        while (true) {
            SocketConnection connection;
            try {
                connection = yield listener.accept_async ();
            } catch (Error e) {
                return;
            }

            yield serve (connection, service);
        }
    }

    private async void serve (SocketConnection connection, Service service) {
        try {
            var credentials = connection.get_socket ().get_credentials ();
            var input = new DataInputStream (connection.input_stream);
            var line = yield input.read_line_async ();
            var answer = service.handle (line ?? "", (uint32) credentials.get_unix_user ());
            yield connection.output_stream.write_all_async ((answer + "\n").data, Priority.DEFAULT, null, null);
            yield connection.close_async ();
        } catch (Error e) {
            warning ("Client error: %s", e.message);
        }
    }

    /**
     * For trying a display by hand (tests/hardware-spike.sh): holds FILE on every active output the way a handoff
     * does, says "armed", and then waits for a line on stdin before letting go.
     */
    public int try_paint (string[] files) {
        var scanout = new Scanout ();
        var frames = new Painter.Frame[files.length];
        for (var i = 0; i < files.length; i++) {
            frames[i] = Painter.Frame () { path = files[i], x = 0, y = 0 };
        }

        var outputs = scanout.prepare (frames);
        if (outputs == 0) {
            printerr ("failed: no display could be held\n");
            return 1;
        }

        var loop = new MainLoop ();
        scanout.shown_everywhere.connect (() => {
            print ("shown at %lld\n", GLib.get_real_time () / 1000);
            stdout.flush ();
        });
        print ("armed %d outputs\n", outputs);
        stdout.flush ();

        // The poll for master runs on this loop; stdin is read on the side
        new Thread<int> ("stdin", () => {
            stdin.read_line ();
            Idle.add (() => {
                loop.quit ();
                return Source.REMOVE;
            });
            return 0;
        });
        loop.run ();
        scanout.release ();
        print ("released\n");
        return 0;
    }
}
