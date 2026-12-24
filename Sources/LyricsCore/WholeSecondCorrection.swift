// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// 判断条件、先后顺序和阈值参考 MxIris MusicPlayer 的 PlaybackPositionTracker.swift（MPL-2.0）：
// https://github.com/MxIris-LyricsX-Project/MusicPlayer
// 提交 f00a7c2edd809daf153814faa07f34188fb13708
// 2026-12-24 为 Seedee 改写：改成对时钟的差值计算，靠前的小差异也要两份印证。

import Foundation

/// 有的播放器只报整秒，偶尔还少一秒。决定这样的读数该不该信，时钟该挪多少。
struct WholeSecondCorrection: Sendable {
    /// 整秒读数的误差到不了这么大，超过就是用户跳转了。
    static let seekThreshold: TimeInterval = 1.5
    /// 差到这么多，就可能是少报的那一秒，不是取整。
    static let missingSecond: TimeInterval = 0.85
    /// 两份整秒读数相差在这以内，算互相印证。
    static let agreement: TimeInterval = 0.25

    /// 播放器说开始播放了，却没给新进度，起点是按收到消息的时刻猜的。
    private var isGuess = false
    /// 等下一份来印证的那份读数与时钟的差。
    private var unconfirmed: TimeInterval?

    init(isGuess: Bool = false) { self.isGuess = isGuess }

    /// `difference` 是读数减去时钟。读数只会偏小，所以比时钟靠前的可信，靠后的多半是取整。
    mutating func shift(for difference: TimeInterval) -> TimeInterval {
        let pending = unconfirmed
        unconfirmed = nil
        let isSeek = abs(difference) >= Self.seekThreshold
        if isSeek || difference > Self.agreement || (isGuess && difference > -Self.missingSecond) {
            isGuess = false
            return difference
        }
        // 靠前一点点可能是抖动，两份都靠前才挪，取小的那份。
        if difference > 0 {
            if let pending, pending > 0 {
                unconfirmed = max(pending, difference) - min(pending, difference)
                return min(pending, difference)
            }
            unconfirmed = difference
            return 0
        }
        guard difference <= -Self.missingSecond else {
            unconfirmed = pending.flatMap { $0 > 0 ? $0 : nil }
            return 0
        }
        // 少了一秒的读数单独一份不算数，接连两份都这样，才是真的慢了。
        if let pending, pending < 0, abs(pending - difference) <= Self.agreement {
            isGuess = false
            return max(pending, difference)
        }
        unconfirmed = difference
        return 0
    }
}
