// The fixture: a folder of frames, and of files that are not
string directory;
const string[] NAMES = { "frame-0x0.png", "frame-1920x0.png", "frame-bad.png", "other.png" };

void frames_up () {
    try {
        directory = DirUtils.make_tmp ("afterimage-XXXXXX");
        foreach (unowned var name in NAMES) {
            FileUtils.set_contents (Path.build_filename (directory, name), "");
        }
    } catch (Error e) {
        error ("%s", e.message);
    }
}

void frames_down () {
    foreach (unowned var name in NAMES) {
        FileUtils.remove (Path.build_filename (directory, name));
    }
    assert_cmpint (DirUtils.remove (directory), CompareOperator.EQ, 0);
}

void main (string[] args) {
    Test.init (ref args);

    var suite = new TestSuite ("afterimage");
    suite.add (new TestCase ("frames", frames_up, () => {
        var frames = Afterimage.Painter.find_frames (directory);
        assert_cmpint (frames.length, CompareOperator.EQ, 2);
        var found_second = false;
        foreach (unowned var frame in frames) {
            if (frame.x == 1920) {
                found_second = true;
                assert_cmpint (frame.y, CompareOperator.EQ, 0);
            }
        }
        assert_true (found_second);

        assert_cmpint (Afterimage.Painter.find_frames (directory + "-missing").length, CompareOperator.EQ, 0);
    }, frames_down));
    TestSuite.get_root ().add_suite ((owned) suite);

    Test.run ();
}
