namespace CrewLog.Domain.Reports;

/// 一行设备工时。主构造函数的参数名和属性名一致，EF Core 能直接用它创建对象
public sealed class EquipmentLine(string equipmentCode, decimal hours, string operatorName)
{
    public string EquipmentCode { get; private set; } = equipmentCode;
    public decimal Hours { get; private set; } = hours;
    public string OperatorName { get; private set; } = operatorName;
}

/// 一行材料进场
public sealed class MaterialLine(string material, decimal quantity, string unit, string deliveryTicket)
{
    public string Material { get; private set; } = material;
    public decimal Quantity { get; private set; } = quantity;
    public string Unit { get; private set; } = unit;
    public string DeliveryTicket { get; private set; } = deliveryTicket;
}