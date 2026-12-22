/*
 * The pictures the greeter's compositor leaves for the helper.
 */
namespace Afterimage.Painter {
    public struct Frame {
        public string path;
        public int x;
        public int y;
    }

    /**
     * Frames are named frame-<x>x<y>.png after where their monitor sits on the screen (frame-0x0.png for a single one)
     */
    public Frame[] find_frames (string directory) {
        Frame[] frames = {};
        try {
            var dir = Dir.open (directory);
            string? name;
            while ((name = dir.read_name ()) != null) {
                if (!name.has_prefix ("frame-") || !name.has_suffix (".png")) {
                    continue;
                }

                var parts = name[6:name.length - 4].split ("x");
                if (parts.length == 2) {
                    frames += Frame () { path = Path.build_filename (directory, name), x = int.parse (parts[0]), y = int.parse (parts[1]) };
                }
            }
        } catch (Error e) {
            // No directory: no frames
        }

        return frames;
    }
}
