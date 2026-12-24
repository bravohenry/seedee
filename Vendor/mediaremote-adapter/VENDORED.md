来源：https://github.com/ungive/mediaremote-adapter
提交：9e9dcbe4f05e322a35e818c256b3e960c3a74f28
许可证：BSD-3-Clause（见 LICENSE），原样引入，未修改。

macOS 15.4 起只有 Apple 签名的进程能读取系统的"正在播放"信息。
这个适配器由系统自带的 /usr/bin/perl 加载，把信息以 JSON 逐行输出。
升级时整体替换 bin、include、src 和 LICENSE，并更新上面的提交号。
