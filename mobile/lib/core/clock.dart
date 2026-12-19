/// 获取当前时间。测试里换成可控的时钟，就能模拟“2 秒之后”
typedef Clock = DateTime Function();

/// 生成唯一 ID。测试里换成可预测的序号
typedef IdGenerator = String Function();