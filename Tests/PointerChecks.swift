import EdgeCore

@main struct PointerChecks {
    static func main() {
        var gate = PointerGate()
        var count = 0
        func check(_ ok: Bool, _ why: String, line: Int = #line) {
            precondition(ok, "Line \(line): \(why)")
            count += 1
        }
        for b in [0, 1, 2, 4] {
            gate = PointerGate()
            check(!gate.suppress(.move, at: 1), "ordinary pointer motion")
            check(!gate.suppress(.down(b), at: 1), "ordinary click")
            gate.update(protect: true, confirmed: false, lifted: false, at: 1.01)
            check(gate.suppress(.move, at: 1.011), "motion before the dead zone")
            check(!gate.suppress(.drag(b), at: 1.012), "preserve preexisting drag")
            check(!gate.suppress(.up(b), at: 1.013), "never orphan a delivered down")
            check(gate.suppress(.down(b), at: 1.014), "press at start")
            check(gate.suppress(.drag(b), at: 1.015), "blocked drag")
            check(!gate.suppress(.up(b+1), at: 1.016), "independent mouse buttons")
            gate.update(protect: true, confirmed: true, lifted: false, at: 1.07)
            check(gate.suppress(.move, at: 1.15), "active swipe")
            gate.update(protect: false, confirmed: false, lifted: true, at: 1.16)
            check(!gate.suppress(.move, at: 1.161), "immediate cursor release")
            check(gate.suppress(.up(b), at: 1.17), "paired release")
            check(gate.suppress(.down(b), at: 1.18), "late tap-to-click")
            gate.update(protect: false, confirmed: false, lifted: true, at: 1.20)
            check(gate.suppress(.up(b), at: 1.23), "late release after tail")
            check(!gate.suppress(.down(b), at: 1.231), "zero frames do not extend tail")
            check(!gate.suppress(.up(b), at: 1.24), "next genuine click")
            gate.update(protect: true, confirmed: true, lifted: false, at: 2)
            check(!gate.suppress(.move, at: 2.13), "lost frame timeout")
            check(!gate.suppress(.down(b), at: 2.14), "lost frame click timeout")
            gate.update(protect: true, confirmed: true, lifted: false, at: 3)
            gate.update(protect: false, confirmed: false, lifted: false, at: 3.01)
            check(!gate.suppress(.move, at: 3.02), "multitouch cancels")
            check(!gate.suppress(.down(b), at: 3.03), "no tail on cancellation")
            gate.update(protect: true, confirmed: true, lifted: false, at: 4)
            gate.update(protect: false, confirmed: false, lifted: true, at: 4.01)
            gate.update(protect: false, confirmed: false, lifted: false, at: 4.02)
            check(!gate.suppress(.down(b), at: 4.03), "centre contact clears click tail")
            gate.update(protect: true, confirmed: true, lifted: false, at: 5)
            check(gate.suppress(.down(b), at: 5.01), "swallow down")
            gate.cancel()
            check(!gate.suppress(.move, at: 5.02), "cancel")
            check(!gate.suppress(.down(b), at: 5.03), "missing up cannot block next press")
            check(!gate.suppress(.drag(b), at: 5.04), "missing up cannot block next drag")
        }
        var scroll = PointerGate()
        scroll.update(protect: true, confirmed: true, lifted: false, at: 1)
        check(!scroll.suppressScroll(momentum: false, at: 1.01), "ordinary one-finger slide")
        scroll.update(protect: true, confirmed: true, lifted: false, at: 2, stackedSwipe: true)
        check(scroll.suppressScroll(momentum: false, at: 2.01), "stacked slide consumes scroll")
        check(!scroll.suppressScroll(momentum: false, at: 2.14), "lost frame expires")
        scroll.update(protect: false, confirmed: false, lifted: true, at: 2.04)
        check(scroll.suppressScroll(momentum: true, at: 2.05), "stacked momentum")
        check(!scroll.suppressScroll(momentum: false, at: 2.05), "new scroll allowed")
        scroll.update(protect: false, confirmed: false, lifted: false, at: 2.06, stackedSwipe: true)
        check(!scroll.suppressScroll(momentum: true, at: 2.07), "centre gesture clears momentum")
        print("PASS · \(count) pointer checks")
    }
}
