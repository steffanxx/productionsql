using System.Data;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using Microsoft.Data.SqlClient;

namespace Production;

public partial class MainWindow : Window
{
    static readonly string Cs =
        @"Server=.;Database=prod;Integrated Security=true;TrustServerCertificate=true";
    List<string> roles = new();

    // Вкладка, таблица, кто может изменять (админ может всё; "-" = вкладка только для админа)
    static readonly (string Title, string Table, string Editors)[] Pages =
    {
        ("Продукция","product","технолог"), ("Материалы","material","снабженец"),
        ("Спецификации","bill_of_materials","технолог"), ("Маршруты","tech_route","технолог"),
        ("Операции","tech_operation","технолог"), ("Поставщики","supplier","снабженец"),
        ("Условия поставки","supplier_material","снабженец"), ("Склады","warehouse","кладовщик"),
        ("Остатки","stock_balance",""), ("Закупки","purchase_order","снабженец"),
        ("Приёмка","purchase_receipt","кладовщик"), ("Потребность","material_need",""),
        ("Заказы","production_order","менеджер,контролёр"), ("Этапы","production_stage","мастер,контролёр"),
        ("Брак","quality_defect","контролёр,мастер"), ("Трудозатраты","work_log","мастер"),
        ("Оборудование","equipment","мастер"), ("Работа оборудования","equipment_usage_log","мастер"),
        ("Сотрудники","employee","кадровик"), ("Квалификации","employee_qualification","кадровик"),
        ("Пользователи","app_user","-"), ("Роли","role","-"), ("Роли пользователей","user_role","-")
    };

    // Выпадающие списки для внешних ключей
    static readonly Dictionary<string, string> Lookups = new()
    {
        ["employee_id"] = "SELECT id,name FROM employee",
        ["product_id"] = "SELECT id,name FROM product",
        ["material_id"] = "SELECT id,name FROM material",
        ["supplier_id"] = "SELECT id,name FROM supplier",
        ["warehouse_id"] = "SELECT id,name FROM warehouse",
        ["route_id"] = "SELECT id,name FROM tech_route",
        ["equipment_id"] = "SELECT id,CONCAT(model,' ',inv_number) AS name FROM equipment",
        ["operation_id"] = "SELECT o.id,CONCAT(r.name,': ',o.name) AS name FROM tech_operation o JOIN tech_route r ON r.id=o.route_id",
        ["stage_id"] = "SELECT s.id,CONCAT(N'№',s.order_id,' ',o.name) AS name FROM production_stage s JOIN tech_operation o ON o.id=s.operation_id",
        ["production_stage.order_id"] = "SELECT id,CONCAT(N'№',id,' ',client) AS name FROM production_order",
        ["purchase_receipt.order_id"] = "SELECT o.id,CONCAT(N'№',o.id,' ',m.name) AS name FROM purchase_order o JOIN material m ON m.id=o.material_id",
        ["user_id"] = "SELECT id,login AS name FROM app_user",
        ["role_id"] = "SELECT id,name FROM role"
    };

    // Выпадающие списки с фиксированными значениями
    static readonly Dictionary<string, string> Choices = new()
    {
        ["product.status"] = "активен,снят с производства",
        ["material.type"] = "сырьё,комплектующее",
        ["warehouse.type"] = "основной,временный,бракованный",
        ["employee.status"] = "работает,уволен",
        ["employee.rate_type"] = "почасовая,оклад",
        ["equipment.status"] = "в работе,в ремонте,на ТО,списано",
        ["purchase_order.status"] = "создан,частично получен,получен,отменён",
        ["production_order.status"] = "запланирован,в работе,на контроле качества,готов к отгрузке,отгружен,приостановлен,отменён,возврат на доработку",
        ["production_stage.status"] = "ожидает,в работе,выполнен",
        ["quality_defect.decision"] = "переработка,списание"
    };

    // Следующий статус по цепочке (кнопка «Следующий статус»)
    static readonly Dictionary<string, string> Next = new()
    {
        ["production_order:запланирован"] = "в работе",
        ["production_order:в работе"] = "на контроле качества",
        ["production_order:на контроле качества"] = "готов к отгрузке",
        ["production_order:готов к отгрузке"] = "отгружен",
        ["production_order:возврат на доработку"] = "в работе",
        ["production_stage:ожидает"] = "в работе",
        ["production_stage:в работе"] = "выполнен",
        ["purchase_order:создан"] = "получен"
    };

    // Русские заголовки столбцов
    static readonly Dictionary<string, string> Names =
        ("id=№;article=Артикул;name=Наименование;category=Категория;description=Описание;unit=Ед. изм.;status=Статус;code=Код;type=Тип;" +
         "min_stock=Мин. остаток;price=Цена;inn=ИНН;phone=Телефон;email=Email;rating=Рейтинг;payment_terms=Условия оплаты;lead_days=Срок, дней;" +
         "discount=Скидка, %;min_qty=Мин. партия;quantity=Количество;order_date=Дата заказа;accepted=Принято;defective=Брак;receipt_date=Дата приёмки;" +
         "client=Клиент;priority=Приоритет (1-5);deadline=Дедлайн;previous_status=Статус до паузы;seq=Порядок;qualification=Квалификация;" +
         "tab_number=Таб. номер;position=Должность;department=Отдел;rate_type=Тип ставки;rate=Ставка;inv_number=Инв. номер;model=Модель;" +
         "specs=Характеристики;start_date=Ввод в экспл.;maintenance_days=ТО раз в, дней;next_maintenance=Следующее ТО;decision=Решение;" +
         "defect_date=Дата;work_date=Дата;used_date=Дата;hours=Часы;login=Логин;password=Пароль;in_stock=На складе;required=Нужно;on_order=Заказано;" +
         "to_buy=Докупить;unit_price=Цена за ед. (со скидкой);equipment_type=Тип оборудования;norm_hours=Норма, ч на ед.;employee_id=Сотрудник;product_id=Продукт;material_id=Материал;supplier_id=Поставщик;warehouse_id=Склад;route_id=Маршрут;" +
         "equipment_id=Оборудование;operation_id=Операция;stage_id=Этап;order_id=Заказ;user_id=Пользователь;role_id=Роль")
        .Split(';').Select(p => p.Split('=')).ToDictionary(p => p[0], p => p[1]);

    public MainWindow() => InitializeComponent();

    static DataTable Query(string sql, params SqlParameter[] args)
    {
        using var adapter = new SqlDataAdapter(sql, Cs);
        adapter.SelectCommand!.Parameters.AddRange(args);
        var table = new DataTable();
        adapter.Fill(table);
        return table;
    }

    static void Try(Action action)
    {
        try { action(); }
        catch (Exception ex) { MessageBox.Show(ex.Message, "Ошибка"); }
    }

    void Login_Click(object sender, RoutedEventArgs e) => Try(() =>
    {
        roles = Query("SELECT r.name FROM app_user u JOIN user_role ur ON ur.user_id=u.id JOIN role r ON r.id=ur.role_id " +
                      "WHERE u.login=@l AND u.password=CONVERT(nvarchar(64),HASHBYTES('SHA2_256',CONCAT(u.id,N':',@p)),2)",
                      new SqlParameter("@l", LoginBox.Text), new SqlParameter("@p", PasswordBox.Password))
            .Rows.Cast<DataRow>().Select(r => (string)r[0]).ToList();
        if (roles.Count == 0) { MessageBox.Show("Неверный логин или пароль, либо не назначена роль"); return; }

        LoginPanel.Visibility = Visibility.Collapsed;
        MainPanel.Visibility = Visibility.Visible;
        foreach (var page in Pages.Where(p => p.Editors != "-" || roles.Contains("админ")))
            Tabs.Items.Add(new TabItem { Header = page.Title, Tag = page });
        Tabs.SelectedIndex = 0;
    });

    void Tabs_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (e.Source != Tabs || Tabs.SelectedItem is not TabItem tab) return;
        // несохранённые изменения не затираем
        if (tab.Content is DataGrid g && ((DataView)g.ItemsSource).Table!.GetChanges() != null) return;
        Try(() => Load(tab));
    }

    void Load(TabItem tab)
    {
        var page = ((string Title, string Table, string Editors))tab.Tag;
        var data = Query($"SELECT * FROM {page.Table} ORDER BY 1");
        foreach (DataRow r in Query($"SELECT COLUMN_NAME,COLUMN_DEFAULT FROM INFORMATION_SCHEMA.COLUMNS " +
                 $"WHERE TABLE_NAME='{page.Table}' AND COLUMN_DEFAULT IS NOT NULL").Rows)
            data.Columns[(string)r[0]]!.DefaultValue = Query($"SELECT {r[1]}").Rows[0][0];

        bool canEdit = page.Table != "material_need" && (roles.Contains("админ") || page.Editors.Split(',').Any(roles.Contains));
        var grid = new DataGrid { IsReadOnly = !canEdit, CanUserAddRows = canEdit, CanUserDeleteRows = canEdit };

        grid.AutoGeneratingColumn += (_, e) =>
        {
            string column = e.PropertyName, key = page.Table + "." + column;
            if (Lookups.TryGetValue(key, out var sql) || Lookups.TryGetValue(column, out sql))
                e.Column = new DataGridComboBoxColumn
                {
                    ItemsSource = Query(sql).DefaultView, SelectedValuePath = "id",
                    DisplayMemberPath = "name", SelectedValueBinding = new Binding(column)
                };
            else if (Choices.TryGetValue(key, out var list))
                e.Column = new DataGridComboBoxColumn { ItemsSource = list.Split(','), SelectedItemBinding = new Binding(column) };
            else if (e.PropertyType == typeof(DateTime))
                ((Binding)((DataGridTextColumn)e.Column).Binding).StringFormat = "dd.MM.yyyy";

            e.Column.Header = Names.GetValueOrDefault(column, column);
            if (column is "id" or "previous_status" or "unit_price") e.Column.IsReadOnly = true;
        };

        grid.ItemsSource = data.DefaultView;
        tab.Content = grid;
    }

    void Save_Click(object sender, RoutedEventArgs e) => Try(() =>
    {
        if (Tabs.SelectedItem is not TabItem { Content: DataGrid grid } tab || grid.IsReadOnly) return;
        grid.CommitEdit(DataGridEditingUnit.Row, true);
        var table = ((string Title, string Table, string Editors))tab.Tag;
        using var adapter = new SqlDataAdapter($"SELECT * FROM {table.Table}", Cs);
        using var builder = new SqlCommandBuilder(adapter); // сам создаёт INSERT, UPDATE, DELETE
        adapter.Update(((DataView)grid.ItemsSource).Table!);
        Load(tab);
    });

    void Next_Click(object sender, RoutedEventArgs e) => Try(() =>
    {
        if (Tabs.SelectedItem is not TabItem { Content: DataGrid { SelectedItem: DataRowView row, IsReadOnly: false } } tab) return;
        var (_, table, _) = ((string, string, string))tab.Tag;
        if (!Next.TryGetValue(table + ":" + row["status"], out var next))
        {
            MessageBox.Show("Выберите строку заказа или этапа, у которой есть следующий статус");
            return;
        }
        row["status"] = next;
        Save_Click(sender, e);
    });

    void Buy_Click(object sender, RoutedEventArgs e) => Try(() =>
    {
        if (!roles.Any(r => r is "админ" or "снабженец")) { MessageBox.Show("Доступно роли «снабженец»"); return; }
        using var connection = new SqlConnection(Cs);
        connection.Open();
        var count = new SqlCommand("EXEC auto_purchase", connection).ExecuteScalar();
        MessageBox.Show($"Создано закупок по потребности: {count}");
        Refresh_Click(sender, e);
    });

    void Refresh_Click(object sender, RoutedEventArgs e) => Try(() =>
    {
        if (Tabs.SelectedItem is TabItem tab) Load(tab);
    });
}
