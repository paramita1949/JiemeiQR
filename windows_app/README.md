# 洁美 Windows

独立桌面工程；安卓工程保留在 ../flutter_app。代码、依赖、测试、Windows runner与构建目录均不互相引用。

运行：C:/tools/flutter/bin/flutter.bat run -d windows
测试：C:/tools/flutter/bin/flutter.bat test
打包：tool/package_windows.ps1

用户数据继续使用 Documents/JiemeiQR，不搬动或替换用户数据库。已有SQLite schema与备份格式保持兼容。

后续包材功能只在本工程扩展，另行确认包材规格、单位、入出库和订单关联后再实施；本轮没有虚构包材模块。
