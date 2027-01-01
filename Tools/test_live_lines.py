"""python3 Tools/test_live_lines.py: checks live_lines.py on invented answers."""
import contextlib, io, unittest
import live_lines

LINE_OF = {f"{line}{i}": line for line in "16" for i in range(10)}


def answer(one, six):
    return {stop: (one if stop[0] == "1" else six) for stop in LINE_OF}


class LiveLinesTest(unittest.TestCase):
    def judge(self, samples, previous=()):
        with contextlib.redirect_stderr(io.StringIO()): return live_lines.judge(LINE_OF, samples, previous)

    def test_a_line_that_repeats_itself_is_stopped(self):
        samples = [answer("4, 8", "3, 11"), answer("2, 6", "3, 11"), answer("7, 12", "3, 11")]
        self.assertEqual(self.judge(samples), ["6"])

    def test_two_moving_platforms_do_not_hide_it(self):  # Line 6 on 1 January 2027
        samples = [answer(str(n), "3, 11") | {"60": str(n), "61": str(n)} for n in (9, 7, 5)]
        self.assertEqual(self.judge(samples), ["6"])

    def test_a_line_that_moves_again_is_cleared(self):
        samples = [answer(str(n), str(n + 1)) for n in (9, 7, 5)]
        self.assertEqual(self.judge(samples, ["6"]), [])

    def test_one_still_gap_changes_nothing(self):
        samples = [answer("9", "4"), answer("7", "4"), answer("5", "2")]
        self.assertEqual(self.judge(samples), [])
        self.assertEqual(self.judge(samples, ["6"]), ["6"])

    def test_night_changes_nothing(self):
        for six in ("", "310, 325"):
            samples = [answer("", six)] * 3
            self.assertEqual(self.judge(samples), [])
            self.assertEqual(self.judge(samples, ["6"]), ["6"])

    def test_a_partial_answer_changes_nothing(self):
        samples = [{"60": "4", "61": "5"}] * 3
        self.assertEqual(self.judge(samples), [])

    def test_every_line_is_watched(self):
        self.assertEqual(set(live_lines.platforms().values()), set("12456"))


if __name__ == "__main__": unittest.main()
