void main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/afterimage/frames", () => {
        try {
        var directory = DirUtils.make_tmp ("afterimage-XXXXXX");
        foreach (var name in new string[] { "frame-0x0.png", "frame-1920x0.png", "frame-bad.png", "other.png" }) {
            FileUtils.set_contents (Path.build_filename (directory, name), "");
        }

        var frames = Afterimage.Painter.find_frames (directory);
        assert (frames.length == 2);
        var found_second = false;
        foreach (unowned var frame in frames) {
            if (frame.x == 1920) {
                found_second = true;
                assert (frame.y == 0);
            }
        }
        assert (found_second);

        assert (Afterimage.Painter.find_frames (directory + "-missing").length == 0);
        } catch (Error e) {
            error ("%s", e.message);
        }
    });

    Test.run ();
}
