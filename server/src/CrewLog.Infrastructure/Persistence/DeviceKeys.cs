using System.Security.Cryptography;
using System.Text;

namespace CrewLog.Infrastructure.Persistence;

/// 设备 API Key 只以 SHA-256 哈希的形式存储。数据库泄露也拿不到可用的 Key
public static class DeviceKeys
{
    public static string Hash(string apiKey) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(apiKey)));
}