import AppKit

@main struct PageWheelChecks {
    static func main() {
        var input = PageWheelInput()
        func check(_ value: Bool, _ message: String) {
            guard value else { FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8)); exit(1) }
        }
        check(input.consume(x: -4, y: 0, phase: .began, momentum: [], precise: true, time: 0) == nil, "微小移动不翻页")
        check(input.consume(x: -20, y: 1, phase: .changed, momentum: [], precise: true, time: 0.02) == 1, "累计小幅触控板事件")
        check(input.consume(x: -80, y: 0, phase: .changed, momentum: [], precise: true, time: 0.6) == nil, "长手势只能翻一页")
        check(input.consume(x: 0, y: 0, phase: .ended, momentum: [], precise: true, time: 0.7) == nil, "抬手不翻页")
        check(input.consume(x: -90, y: 0, phase: [], momentum: .began, precise: true, time: 0.8) == nil, "忽略惯性开始")
        check(input.consume(x: -60, y: 0, phase: [], momentum: .changed, precise: true, time: 1.2) == nil, "忽略长惯性尾部")
        check(input.consume(x: 26, y: 2, phase: .began, momentum: [], precise: true, time: 1.3) == -1, "下一次反向手势可返回")
        check(input.consume(x: 0, y: 0, phase: .cancelled, momentum: [], precise: true, time: 1.4) == nil, "取消不翻页")
        check(input.consume(x: 0, y: -30, phase: .began, momentum: [], precise: true, time: 1.5) == 1, "支持竖向翻页")
        input = PageWheelInput()
        // Ordinary wheels use line units. User feedback requires immediate mouse
        // response, replacing the old assertion that dropped input for 320 ms.
        check(input.consume(x: 0, y: -1, phase: [], momentum: [], precise: false, time: 2) == 1, "普通鼠标一行刻度立即翻页")
        check(input.consume(x: 0, y: 1, phase: [], momentum: [], precise: false, time: 2.05) == -1, "50毫秒内反向立即响应")
        check(input.consume(x: -900, y: 50, phase: [], momentum: [], precise: false, time: 2.06) == 1, "大幅主轴事件最多翻一页")
        check(input.consume(x: 0, y: 0, phase: [], momentum: [], precise: false, time: 2.07) == nil, "零位移不翻页且大幅事件没有待处理余量")
        check(input.consume(x: 1, y: 0, phase: [], momentum: [], precise: false, time: 2.08) == -1, "支持普通鼠标横向主轴刻度")
        for index in 0..<24 {
            check(input.consume(x: 0, y: -1, phase: [], momentum: [], precise: false, time: 3 + Double(index) * 0.25) == 1, "慢速一行刻度不能因间隔清零而失效")
        }
        for index in 0..<60 {
            let direction = index.isMultiple(of: 2) ? 1 : -1
            check(input.consume(x: 0, y: Double(-direction), phase: [], momentum: [], precise: false, time: 10 + Double(index) * 0.01) == direction, "连续快速反向不能逐次积压或丢弃")
        }
        input = PageWheelInput()
        check(input.consume(x: 0, y: -3, phase: [], momentum: [], precise: false, time: 30) == 1, "快速滚动首个刻度立即翻页")
        check(input.consume(x: 0, y: -2, phase: [], momentum: [], precise: false, time: 30.02) == nil, "同一次快速滚动只翻一页")
        check(input.consume(x: 0, y: 0, phase: [], momentum: [], precise: false, time: 30.04) == nil, "连续滚动中的零位移不翻页也不打断阻尼")
        check(input.consume(x: 0, y: -4, phase: [], momentum: [], precise: false, time: 30.06) == nil, "快速滚动持续连发不得连翻多页")
        check(input.consume(x: 0, y: -1, phase: [], momentum: [], precise: false, time: 30.5) == 1, "停顿后再次滚动翻到下一页")
        check(input.consume(x: 0, y: 1, phase: [], momentum: [], precise: false, time: 30.53) == -1, "滚动中反向立即回翻")
        input = PageWheelInput()
        check(input.consume(x: 0, y: -12, phase: [], momentum: [], precise: true, time: 20) == nil, "无phase的精确设备仍累计点单位")
        check(input.consume(x: 0, y: -12, phase: [], momentum: [], precise: true, time: 20.02) == 1, "保留无phase精确设备的累计阈值")
        check(input.consume(x: 0, y: 30, phase: [], momentum: [], precise: true, time: 20.05) == nil, "未有硬件证据前保留无phase精确设备限频")
        check(input.consume(x: 0, y: 30, phase: [], momentum: [], precise: true, time: 20.4) == -1, "无phase精确设备仍可在原间隔后反向")
        print("PASS: immediate line-unit mouse wheel input with one-page-per-scroll damping, 50ms reversals, single-page large deltas, sustained slow/rapid input, accumulated trackpad gestures and unchanged unphased precise-device policy")
    }
}
