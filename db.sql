USE master;
GO
IF DB_ID(N'prod') IS NOT NULL
BEGIN
  ALTER DATABASE prod SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
  DROP DATABASE prod;
END;
GO
CREATE DATABASE prod;
GO
USE prod;
GO
-- Пользователи и сотрудники
CREATE TABLE employee(id int IDENTITY PRIMARY KEY, tab_number nvarchar(20) NOT NULL UNIQUE,
  name nvarchar(200) NOT NULL, position nvarchar(100), department nvarchar(100),
  rate_type nvarchar(20) NOT NULL DEFAULT N'оклад' CHECK(rate_type IN(N'почасовая',N'оклад')), rate decimal(12,2) NOT NULL DEFAULT 0 CHECK(rate>=0),
  status nvarchar(20) NOT NULL DEFAULT N'работает' CHECK(status IN(N'работает',N'уволен')));
CREATE TABLE employee_qualification(employee_id int REFERENCES employee, qualification nvarchar(100), PRIMARY KEY(employee_id,qualification));
CREATE TABLE app_user(id int IDENTITY PRIMARY KEY, login nvarchar(50) NOT NULL UNIQUE, password nvarchar(100) NOT NULL, employee_id int REFERENCES employee);
CREATE TABLE role(id int IDENTITY PRIMARY KEY, name nvarchar(50) NOT NULL UNIQUE);
CREATE TABLE user_role(user_id int REFERENCES app_user ON DELETE CASCADE, role_id int REFERENCES role, PRIMARY KEY(user_id,role_id));

-- Справочники
CREATE TABLE product(id int IDENTITY PRIMARY KEY, article nvarchar(50) NOT NULL UNIQUE, name nvarchar(200) NOT NULL,
  category nvarchar(100), description nvarchar(500), unit nvarchar(20) NOT NULL DEFAULT N'шт',
  status nvarchar(30) NOT NULL DEFAULT N'активен' CHECK(status IN(N'активен',N'снят с производства')));
CREATE TABLE material(id int IDENTITY PRIMARY KEY, code nvarchar(50) NOT NULL UNIQUE, name nvarchar(200) NOT NULL,
  type nvarchar(20) NOT NULL DEFAULT N'сырьё' CHECK(type IN(N'сырьё',N'комплектующее')), unit nvarchar(20) NOT NULL DEFAULT N'шт',
  min_stock decimal(12,2) NOT NULL DEFAULT 0 CHECK(min_stock>=0), price decimal(12,2) NOT NULL DEFAULT 0 CHECK(price>=0));
CREATE TABLE bill_of_materials(product_id int REFERENCES product, material_id int REFERENCES material,
  quantity decimal(12,2) NOT NULL DEFAULT 1 CHECK(quantity>0), PRIMARY KEY(product_id,material_id));
CREATE TABLE tech_route(id int IDENTITY PRIMARY KEY, product_id int NOT NULL UNIQUE REFERENCES product, name nvarchar(200) NOT NULL);
CREATE TABLE tech_operation(id int IDENTITY PRIMARY KEY, route_id int NOT NULL REFERENCES tech_route,
  seq int NOT NULL, name nvarchar(100) NOT NULL, qualification nvarchar(100), equipment_type nvarchar(100),
  norm_hours decimal(6,1) NOT NULL DEFAULT 1 CHECK(norm_hours>0), UNIQUE(route_id,seq));
CREATE TABLE supplier(id int IDENTITY PRIMARY KEY, inn nvarchar(12) NOT NULL UNIQUE CHECK(LEN(inn) IN(10,12) AND inn NOT LIKE '%[^0-9]%'),
  name nvarchar(200) NOT NULL, phone nvarchar(30), email nvarchar(100), rating int NOT NULL DEFAULT 5 CHECK(rating BETWEEN 1 AND 5), payment_terms nvarchar(200));
CREATE TABLE supplier_material(supplier_id int REFERENCES supplier, material_id int REFERENCES material,
  lead_days int NOT NULL DEFAULT 7, discount decimal(5,2) NOT NULL DEFAULT 0 CHECK(discount BETWEEN 0 AND 100),
  min_qty decimal(12,2) NOT NULL DEFAULT 1, price decimal(12,2) NOT NULL DEFAULT 0, PRIMARY KEY(supplier_id,material_id));
CREATE TABLE equipment(id int IDENTITY PRIMARY KEY, inv_number nvarchar(50) NOT NULL UNIQUE, model nvarchar(100) NOT NULL,
  type nvarchar(100), specs nvarchar(500), start_date date NOT NULL DEFAULT CONVERT(date,GETDATE()),
  status nvarchar(20) NOT NULL DEFAULT N'в работе' CHECK(status IN(N'в работе',N'в ремонте',N'на ТО',N'списано')),
  maintenance_days int NOT NULL DEFAULT 90 CHECK(maintenance_days>0), next_maintenance date);

-- Склады и закупки
CREATE TABLE warehouse(id int IDENTITY PRIMARY KEY, name nvarchar(100) NOT NULL UNIQUE,
  type nvarchar(20) NOT NULL CHECK(type IN(N'основной',N'временный',N'бракованный')));
CREATE TABLE stock_balance(warehouse_id int REFERENCES warehouse, material_id int REFERENCES material,
  quantity decimal(12,2) NOT NULL DEFAULT 0 CHECK(quantity>=0), PRIMARY KEY(warehouse_id,material_id));
CREATE TABLE purchase_order(id int IDENTITY PRIMARY KEY, supplier_id int NOT NULL, material_id int NOT NULL,
  quantity decimal(12,2) NOT NULL DEFAULT 1 CHECK(quantity>0), order_date date NOT NULL DEFAULT CONVERT(date,GETDATE()),
  status nvarchar(30) NOT NULL DEFAULT N'создан' CHECK(status IN(N'создан',N'частично получен',N'получен',N'отменён')),
  unit_price decimal(12,2), FOREIGN KEY(supplier_id,material_id) REFERENCES supplier_material);
CREATE TABLE purchase_receipt(id int IDENTITY PRIMARY KEY, order_id int NOT NULL REFERENCES purchase_order,
  warehouse_id int NOT NULL REFERENCES warehouse, accepted decimal(12,2) NOT NULL DEFAULT 0 CHECK(accepted>=0),
  defective decimal(12,2) NOT NULL DEFAULT 0 CHECK(defective>=0), receipt_date date NOT NULL DEFAULT CONVERT(date,GETDATE()));

-- Производство
CREATE TABLE production_order(id int IDENTITY PRIMARY KEY, client nvarchar(200) NOT NULL,
  product_id int NOT NULL REFERENCES product, quantity int NOT NULL DEFAULT 1 CHECK(quantity>0),
  priority int NOT NULL DEFAULT 3 CHECK(priority BETWEEN 1 AND 5), deadline date NOT NULL DEFAULT DATEADD(day,14,GETDATE()),
  status nvarchar(30) NOT NULL DEFAULT N'запланирован', previous_status nvarchar(30));
CREATE TABLE production_stage(id int IDENTITY PRIMARY KEY, order_id int NOT NULL REFERENCES production_order,
  operation_id int NOT NULL REFERENCES tech_operation, employee_id int REFERENCES employee, equipment_id int REFERENCES equipment,
  status nvarchar(20) NOT NULL DEFAULT N'ожидает' CHECK(status IN(N'ожидает',N'в работе',N'выполнен')), UNIQUE(order_id,operation_id));
CREATE TABLE quality_defect(id int IDENTITY PRIMARY KEY, stage_id int NOT NULL REFERENCES production_stage,
  quantity int NOT NULL DEFAULT 1 CHECK(quantity>0), description nvarchar(500) NOT NULL,
  decision nvarchar(20) NOT NULL DEFAULT N'переработка' CHECK(decision IN(N'переработка',N'списание')), defect_date date NOT NULL DEFAULT CONVERT(date,GETDATE()));
CREATE TABLE work_log(id int IDENTITY PRIMARY KEY, stage_id int NOT NULL REFERENCES production_stage,
  employee_id int NOT NULL REFERENCES employee, work_date date NOT NULL DEFAULT CONVERT(date,GETDATE()), hours decimal(8,1) NOT NULL DEFAULT 1 CHECK(hours>0));
CREATE TABLE equipment_usage_log(id int IDENTITY PRIMARY KEY, stage_id int NOT NULL REFERENCES production_stage,
  equipment_id int NOT NULL REFERENCES equipment, used_date date NOT NULL DEFAULT CONVERT(date,GETDATE()), hours decimal(8,1) NOT NULL DEFAULT 1 CHECK(hours>0));
GO

-- Планирование: потребность в материалах под запланированные заказы и минимальный остаток
CREATE VIEW material_need AS
SELECT m.id AS material_id, m.code, m.unit, m.min_stock,
  ISNULL(s.q,0) AS in_stock, ISNULL(n.q,0) AS required, ISNULL(p.q,0) AS on_order,
  CASE WHEN ISNULL(n.q,0)+m.min_stock-ISNULL(s.q,0)-ISNULL(p.q,0)>0
       THEN ISNULL(n.q,0)+m.min_stock-ISNULL(s.q,0)-ISNULL(p.q,0) ELSE 0 END AS to_buy
FROM material m
LEFT JOIN (SELECT b.material_id, SUM(b.quantity) AS q FROM stock_balance b JOIN warehouse w ON w.id=b.warehouse_id
  WHERE w.type=N'основной' GROUP BY b.material_id) s ON s.material_id=m.id
LEFT JOIN (SELECT b.material_id, SUM(b.quantity*o.quantity) AS q FROM bill_of_materials b JOIN production_order o ON o.product_id=b.product_id
  WHERE o.status=N'запланирован' OR (o.previous_status=N'запланирован' AND o.status=N'приостановлен') GROUP BY b.material_id) n ON n.material_id=m.id
LEFT JOIN (SELECT o.material_id, SUM(o.quantity-ISNULL(r.q,0)) AS q FROM purchase_order o
  LEFT JOIN (SELECT order_id, SUM(accepted) AS q FROM purchase_receipt GROUP BY order_id) r ON r.order_id=o.id
  WHERE o.status IN(N'создан',N'частично получен') GROUP BY o.material_id) p ON p.material_id=m.id;
GO

-- Хеширование пароля
CREATE TRIGGER hash_password ON app_user AFTER INSERT, UPDATE AS
BEGIN
  SET NOCOUNT ON;
  UPDATE u SET password=CONVERT(nvarchar(64),HASHBYTES('SHA2_256',CONCAT(u.id,N':',u.password)),2)
  FROM app_user u JOIN inserted i ON i.id=u.id LEFT JOIN deleted d ON d.id=i.id
  WHERE d.id IS NULL OR i.password<>d.password;
END;
GO

-- Минимальная партия
CREATE TRIGGER check_purchase ON purchase_order AFTER INSERT AS
BEGIN
  SET NOCOUNT ON;
  IF EXISTS(SELECT 1 FROM inserted i JOIN supplier_material s ON s.supplier_id=i.supplier_id AND s.material_id=i.material_id
            WHERE i.quantity<s.min_qty)
    THROW 50000, N'Количество меньше минимальной партии поставщика', 1;
  UPDATE p SET unit_price=s.price*(1-s.discount/100)  -- цена со скидкой поставщика
  FROM purchase_order p JOIN inserted i ON i.id=p.id
  JOIN supplier_material s ON s.supplier_id=i.supplier_id AND s.material_id=i.material_id;
END;
GO

-- Приёмка: остатки и статус закупки
CREATE TRIGGER receive_material ON purchase_receipt AFTER INSERT, UPDATE, DELETE AS
BEGIN
  SET NOCOUNT ON;
  IF EXISTS(SELECT 1 FROM deleted) THROW 50000, N'Проведённую приёмку нельзя изменить или удалить', 1;
  IF (SELECT COUNT(*) FROM inserted)>1 THROW 50000, N'Добавляйте по одной приёмке', 1;
  DECLARE @order int, @wh int, @acc decimal(12,2), @def decimal(12,2), @mat int, @qty decimal(12,2), @status nvarchar(30), @total decimal(12,2);
  SELECT @order=order_id, @wh=warehouse_id, @acc=accepted, @def=defective FROM inserted;
  SELECT @mat=material_id, @qty=quantity, @status=status FROM purchase_order WITH (UPDLOCK) WHERE id=@order;
  IF @status IN(N'получен',N'отменён') THROW 50000, N'Закупка уже закрыта', 1;
  IF EXISTS(SELECT 1 FROM warehouse WHERE id=@wh AND type=N'бракованный') THROW 50000, N'Годный материал нельзя принять на склад брака', 1;
  SELECT @total=SUM(accepted) FROM purchase_receipt WHERE order_id=@order;
  IF @total>@qty THROW 50000, N'Принято больше, чем заказано', 1;
  UPDATE stock_balance SET quantity=quantity+@acc WHERE warehouse_id=@wh AND material_id=@mat;
  IF @@ROWCOUNT=0 INSERT INTO stock_balance VALUES(@wh,@mat,@acc);
  IF @def>0
  BEGIN
    DECLARE @bad int = (SELECT TOP 1 id FROM warehouse WHERE type=N'бракованный');
    UPDATE stock_balance SET quantity=quantity+@def WHERE warehouse_id=@bad AND material_id=@mat;
    IF @@ROWCOUNT=0 INSERT INTO stock_balance VALUES(@bad,@mat,@def);
  END;
  IF @total>0 UPDATE purchase_order SET status=CASE WHEN @total=@qty THEN N'получен' ELSE N'частично получен' END WHERE id=@order;
END;
GO

-- Статусы производственного заказа
CREATE TRIGGER order_status ON production_order AFTER INSERT, UPDATE AS
BEGIN
  SET NOCOUNT ON;
  IF (SELECT COUNT(*) FROM inserted)>1 THROW 50000, N'Изменяйте по одному заказу', 1;
  DECLARE @id int, @product int, @qty int, @new nvarchar(30), @old nvarchar(30), @prev nvarchar(30), @old_product int, @old_qty int;
  SELECT @id=id, @product=product_id, @qty=quantity, @new=status FROM inserted;
  SELECT @old=status, @prev=previous_status, @old_product=product_id, @old_qty=quantity FROM deleted;

  IF @old IS NULL  -- новый заказ
  BEGIN
    IF @new<>N'запланирован' THROW 50000, N'Новый заказ должен иметь статус «запланирован»', 1;
    IF EXISTS(SELECT 1 FROM product WHERE id=@product AND status<>N'активен') THROW 50000, N'Продукт снят с производства', 1;
    IF NOT EXISTS(SELECT 1 FROM tech_route t JOIN tech_operation o ON o.route_id=t.id WHERE t.product_id=@product)
      THROW 50000, N'Для продукта не задан технологический маршрут', 1;
    RETURN;
  END;
  IF @product<>@old_product OR (@qty<>@old_qty AND @old<>N'запланирован')
    THROW 50000, N'Продукт нельзя менять, а количество можно менять только у запланированного заказа', 1;
  IF @new=@old
  BEGIN
    UPDATE production_order SET previous_status=@prev WHERE id=@id;
    RETURN;
  END;
  IF NOT (
    (@old=N'запланирован' AND @new=N'в работе') OR
    (@old=N'в работе' AND @new=N'на контроле качества') OR
    (@old=N'на контроле качества' AND @new IN(N'готов к отгрузке',N'возврат на доработку')) OR
    (@old=N'готов к отгрузке' AND @new=N'отгружен') OR
    (@old=N'отгружен' AND @new=N'возврат на доработку') OR
    (@old=N'возврат на доработку' AND @new=N'в работе') OR
    (@old=N'приостановлен' AND @new IN(@prev,N'отменён')) OR
    (@old NOT IN(N'отгружен',N'отменён',N'приостановлен') AND @new IN(N'приостановлен',N'отменён')))
  BEGIN
    DECLARE @msg nvarchar(200) = CONCAT(N'Недопустимый переход: ',@old,N' → ',@new);
    THROW 50000, @msg, 1;
  END;
  IF @new=N'на контроле качества' AND EXISTS(SELECT 1 FROM production_stage WHERE order_id=@id AND status<>N'выполнен')
    THROW 50000, N'Не все этапы выполнены', 1;
  IF @old=N'запланирован' AND @new=N'в работе'  -- списание материалов со склада
  BEGIN
    DECLARE @wh int = (SELECT TOP 1 id FROM warehouse WHERE type=N'основной' ORDER BY id);
    IF EXISTS(SELECT 1 FROM bill_of_materials b LEFT JOIN stock_balance s ON s.material_id=b.material_id AND s.warehouse_id=@wh
              WHERE b.product_id=@product AND ISNULL(s.quantity,0)<b.quantity*@qty)
      THROW 50000, N'Недостаточно материалов на основном складе (см. «Потребность»)', 1;
    UPDATE s SET quantity=s.quantity-b.quantity*@qty
    FROM stock_balance s JOIN bill_of_materials b ON b.material_id=s.material_id
    WHERE s.warehouse_id=@wh AND b.product_id=@product;
  END;
  IF @new=N'возврат на доработку' UPDATE production_stage SET status=N'ожидает' WHERE order_id=@id;
  IF @new=N'в работе' AND NOT EXISTS(SELECT 1 FROM production_stage WHERE order_id=@id AND status=N'в работе')  -- старт первого этапа
    UPDATE production_stage SET status=N'в работе' WHERE id=(SELECT TOP 1 s.id FROM production_stage s
      JOIN tech_operation o ON o.id=s.operation_id WHERE s.order_id=@id AND s.status=N'ожидает' ORDER BY o.seq);
  UPDATE production_order SET previous_status=CASE WHEN @new=N'приостановлен' THEN @old END WHERE id=@id;
END;
GO

-- Этапы создаются автоматически по маршруту; сотрудник (с нужной квалификацией, наименее загруженный) и оборудование назначаются сами
CREATE TRIGGER create_stages ON production_order AFTER INSERT AS
BEGIN
  SET NOCOUNT ON;
  INSERT INTO production_stage(order_id,operation_id,employee_id,equipment_id)
  SELECT i.id, o.id,
    (SELECT TOP 1 e.id FROM employee e WHERE e.status=N'работает' AND (ISNULL(o.qualification,N'')=N''
       OR EXISTS(SELECT 1 FROM employee_qualification q WHERE q.employee_id=e.id AND q.qualification=o.qualification))
     ORDER BY (SELECT COUNT(*) FROM production_stage s WHERE s.employee_id=e.id AND s.status<>N'выполнен'), e.id),
    (SELECT TOP 1 q.id FROM equipment q WHERE q.status=N'в работе' AND q.type=o.equipment_type ORDER BY q.id)
  FROM inserted i JOIN tech_route t ON t.product_id=i.product_id JOIN tech_operation o ON o.route_id=t.id
  ORDER BY i.id, o.seq;
END;
GO

-- Назначение ресурсов и порядок этапов
CREATE TRIGGER check_stage ON production_stage AFTER UPDATE AS
BEGIN
  SET NOCOUNT ON;
  IF EXISTS(SELECT 1 FROM inserted i JOIN deleted d ON d.id=i.id JOIN employee e ON e.id=i.employee_id
            WHERE ISNULL(d.employee_id,0)<>e.id AND e.status=N'уволен')
    THROW 50000, N'Сотрудник уволен', 1;
  IF EXISTS(SELECT 1 FROM inserted i JOIN deleted d ON d.id=i.id JOIN tech_operation o ON o.id=i.operation_id
            WHERE ISNULL(d.employee_id,0)<>i.employee_id AND o.qualification<>N''
              AND NOT EXISTS(SELECT 1 FROM employee_qualification q WHERE q.employee_id=i.employee_id AND q.qualification=o.qualification))
    THROW 50000, N'У сотрудника нет нужной квалификации', 1;
  IF EXISTS(SELECT 1 FROM inserted i JOIN deleted d ON d.id=i.id JOIN equipment e ON e.id=i.equipment_id
            WHERE ISNULL(d.equipment_id,0)<>e.id AND e.status<>N'в работе')
    THROW 50000, N'Оборудование недоступно', 1;
  IF EXISTS(SELECT 1 FROM inserted i JOIN deleted d ON d.id=i.id JOIN production_order p ON p.id=i.order_id
            WHERE i.status<>d.status AND i.status<>N'ожидает' AND p.status<>N'в работе')
    THROW 50000, N'Заказ не в работе', 1;
  IF EXISTS(SELECT 1 FROM inserted i JOIN deleted d ON d.id=i.id JOIN tech_operation o ON o.id=i.operation_id
            JOIN production_stage s ON s.order_id=i.order_id JOIN tech_operation po ON po.id=s.operation_id
            WHERE i.status<>d.status AND i.status<>N'ожидает' AND po.seq<o.seq AND s.status<>N'выполнен')
    THROW 50000, N'Предыдущий этап не выполнен', 1;
END;
GO

-- Завершение этапа: трудозатраты и работа оборудования пишутся сами, следующий этап стартует сам,
-- после последнего этапа заказ уходит на контроль качества
CREATE TRIGGER stage_done ON production_stage AFTER UPDATE AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @done TABLE(id int, order_id int, employee_id int, equipment_id int, operation_id int);
  INSERT INTO @done SELECT i.id,i.order_id,i.employee_id,i.equipment_id,i.operation_id
    FROM inserted i JOIN deleted d ON d.id=i.id WHERE i.status=N'выполнен' AND d.status<>N'выполнен';
  IF NOT EXISTS(SELECT 1 FROM @done) RETURN;
  INSERT INTO work_log(stage_id,employee_id,hours)
    SELECT x.id,x.employee_id,o.norm_hours*p.quantity FROM @done x
    JOIN tech_operation o ON o.id=x.operation_id JOIN production_order p ON p.id=x.order_id WHERE x.employee_id IS NOT NULL;
  INSERT INTO equipment_usage_log(stage_id,equipment_id,hours)
    SELECT x.id,x.equipment_id,o.norm_hours*p.quantity FROM @done x
    JOIN tech_operation o ON o.id=x.operation_id JOIN production_order p ON p.id=x.order_id WHERE x.equipment_id IS NOT NULL;
  UPDATE production_stage SET status=N'в работе' WHERE id IN
    (SELECT (SELECT TOP 1 s.id FROM production_stage s JOIN tech_operation o ON o.id=s.operation_id
             WHERE s.order_id=x.order_id AND s.status=N'ожидает' ORDER BY o.seq) FROM @done x);
  UPDATE production_order SET status=N'на контроле качества'
  WHERE status=N'в работе' AND id IN(SELECT order_id FROM @done)
    AND NOT EXISTS(SELECT 1 FROM production_stage s WHERE s.order_id=production_order.id AND s.status<>N'выполнен');
END;
GO

-- Брак с решением «переработка» у заказа на контроле или отгруженного возвращает заказ на доработку
CREATE TRIGGER defect_rework ON quality_defect AFTER INSERT AS
BEGIN
  SET NOCOUNT ON;
  UPDATE production_order SET status=N'возврат на доработку'
  WHERE status IN(N'на контроле качества',N'отгружен')
    AND id IN(SELECT s.order_id FROM inserted i JOIN production_stage s ON s.id=i.stage_id WHERE i.decision=N'переработка');
END;
GO

-- График ТО: следующая дата считается сама
CREATE TRIGGER equipment_maintenance ON equipment AFTER INSERT, UPDATE AS
BEGIN
  SET NOCOUNT ON;
  UPDATE e SET next_maintenance=DATEADD(day,e.maintenance_days,CASE WHEN d.id IS NULL THEN e.start_date ELSE CONVERT(date,GETDATE()) END)
  FROM equipment e JOIN inserted i ON i.id=e.id LEFT JOIN deleted d ON d.id=e.id
  WHERE e.next_maintenance IS NULL OR (d.status=N'на ТО' AND i.status<>N'на ТО');
END;
GO

-- Автозакупка: на каждый недостающий материал создаётся заказ лучшему поставщику (рейтинг, затем цена со скидкой)
CREATE PROCEDURE auto_purchase AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @before int = (SELECT COUNT(*) FROM purchase_order);
  INSERT INTO purchase_order(supplier_id,material_id,quantity)
  SELECT b.supplier_id, n.material_id, CASE WHEN n.to_buy>b.min_qty THEN n.to_buy ELSE b.min_qty END
  FROM material_need n
  CROSS APPLY (SELECT TOP 1 s.supplier_id, s.min_qty FROM supplier_material s JOIN supplier u ON u.id=s.supplier_id
               WHERE s.material_id=n.material_id ORDER BY u.rating DESC, s.price*(1-s.discount/100)) b
  WHERE n.to_buy>0;
  SELECT COUNT(*)-@before;
END;
GO

-- Начальные данные: справочники
INSERT INTO role(name) VALUES(N'админ'),(N'технолог'),(N'снабженец'),(N'кладовщик'),(N'менеджер'),(N'мастер'),(N'контролёр'),(N'кадровик');
INSERT INTO warehouse(name,type) VALUES(N'Основной склад',N'основной'),(N'Временный склад',N'временный'),(N'Склад брака',N'бракованный');
GO

-- ДЕМО-ДАННЫЕ (триггеры отключены, чтобы загрузить заказы сразу в разных статусах)
ALTER TABLE purchase_order DISABLE TRIGGER ALL;
ALTER TABLE purchase_receipt DISABLE TRIGGER ALL;
ALTER TABLE production_order DISABLE TRIGGER ALL;
ALTER TABLE production_stage DISABLE TRIGGER ALL;
ALTER TABLE quality_defect DISABLE TRIGGER ALL;
ALTER TABLE equipment DISABLE TRIGGER ALL;

INSERT INTO employee(tab_number,name,position,department,rate_type,rate,status) VALUES
(N'E001',N'Иванов Сергей Петрович',N'Столяр',N'Заготовительный цех',N'почасовая',450,N'работает'),
(N'E002',N'Петров Алексей Иванович',N'Столяр',N'Заготовительный цех',N'почасовая',450,N'работает'),
(N'E003',N'Сидоров Михаил Андреевич',N'Сборщик',N'Сборочный цех',N'почасовая',420,N'работает'),
(N'E004',N'Кузнецова Ольга Николаевна',N'Сборщик',N'Сборочный цех',N'почасовая',420,N'работает'),
(N'E005',N'Морозов Дмитрий Олегович',N'Контролёр ОТК',N'ОТК',N'оклад',55000,N'работает'),
(N'E006',N'Волкова Анна Сергеевна',N'Упаковщик',N'Склад готовой продукции',N'почасовая',350,N'работает'),
(N'E007',N'Соколов Игорь Викторович',N'Мастер участка',N'Производство',N'оклад',80000,N'работает'),
(N'E008',N'Беляев Павел Юрьевич',N'Менеджер по закупкам',N'Снабжение',N'оклад',70000,N'работает'),
(N'E009',N'Орлова Татьяна Ивановна',N'Кладовщик',N'Склад',N'оклад',50000,N'работает'),
(N'E010',N'Фёдоров Николай Павлович',N'Сборщик',N'Сборочный цех',N'почасовая',420,N'уволен'),
(N'E011',N'Новикова Елена Андреевна',N'Технолог',N'Технический отдел',N'оклад',75000,N'работает'),
(N'E012',N'Лебедев Артём Игоревич',N'Менеджер по продажам',N'Отдел продаж',N'оклад',68000,N'работает'),
(N'E013',N'Захарова Мария Петровна',N'Специалист по кадрам',N'Отдел кадров',N'оклад',60000,N'работает');
INSERT INTO employee_qualification(employee_id,qualification) VALUES
(1,N'Раскрой и обработка'),(2,N'Раскрой и обработка'),(7,N'Раскрой и обработка'),
(3,N'Сборка мебели'),(4,N'Сборка мебели'),(7,N'Сборка мебели'),(10,N'Сборка мебели'),
(5,N'Контроль качества'),(7,N'Контроль качества'),(6,N'Упаковка');

INSERT INTO app_user(login,password,employee_id) VALUES
(N'admin',N'admin',NULL),(N'tech',N'tech',11),(N'buyer',N'buyer',8),(N'store',N'store',9),
(N'manager',N'manager',12),(N'master',N'master',7),(N'qc',N'qc',5),(N'hr',N'hr',13);
INSERT INTO user_role(user_id,role_id) VALUES(1,1),(2,2),(3,3),(4,4),(5,5),(6,6),(7,7),(8,8);

INSERT INTO product(article,name,category,description,unit,status) VALUES
(N'T-100',N'Стол обеденный',N'Столы',N'Стол из массива дуба 1400×800 мм',N'шт',N'активен'),
(N'S-200',N'Шкаф-купе',N'Шкафы',N'Шкаф-купе двухдверный 1800×600×2400 мм',N'шт',N'активен'),
(N'C-300',N'Стул мягкий',N'Стулья',N'Стул с мягким сиденьем, каркас из дуба',N'шт',N'активен'),
(N'K-400',N'Кровать двуспальная',N'Кровати',N'Кровать 1600×2000 мм с изголовьем',N'шт',N'активен'),
(N'B-050',N'Тумба прикроватная',N'Тумбы',N'Модель прошлых лет',N'шт',N'снят с производства');

INSERT INTO material(code,name,type,unit,min_stock,price) VALUES
(N'M-001',N'Брус дубовый 50×50',N'сырьё',N'м',50,850),
(N'M-002',N'Щит мебельный дуб',N'сырьё',N'м²',20,3200),
(N'M-003',N'ЛДСП 16 мм',N'сырьё',N'м²',40,780),
(N'M-004',N'Кромка ПВХ',N'сырьё',N'м',100,25),
(N'M-005',N'Фурнитура (комплект)',N'комплектующее',N'шт',30,450),
(N'M-006',N'Направляющие шкафа-купе',N'комплектующее',N'компл',10,1800),
(N'M-007',N'Лак мебельный',N'сырьё',N'л',15,950),
(N'M-008',N'Упаковочная плёнка',N'сырьё',N'м',200,18),
(N'M-009',N'Ткань обивочная',N'сырьё',N'м',30,520),
(N'M-010',N'Пенополиуретан',N'сырьё',N'м²',15,640);

INSERT INTO bill_of_materials(product_id,material_id,quantity) VALUES
(1,2,1.5),(1,1,4),(1,5,1),(1,7,0.5),(1,8,3),
(2,3,12),(2,4,20),(2,5,2),(2,6,1),(2,8,6),
(3,1,2),(3,9,1.2),(3,10,0.5),(3,5,1),(3,7,0.2),(3,8,1.5),
(4,2,3),(4,1,6),(4,5,2),(4,7,0.8),(4,8,5);

INSERT INTO tech_route(product_id,name) VALUES
(1,N'Маршрут: стол обеденный'),(2,N'Маршрут: шкаф-купе'),(3,N'Маршрут: стул мягкий'),(4,N'Маршрут: кровать');
INSERT INTO tech_operation(route_id,seq,name,qualification,equipment_type,norm_hours) VALUES
(1,1,N'Заготовка',N'Раскрой и обработка',N'Форматно-раскроечный станок',2.0),(1,2,N'Сборка',N'Сборка мебели',N'Сборочный стол',3.0),
(1,3,N'Тестирование',N'Контроль качества',N'Испытательный стенд',0.5),(1,4,N'Упаковка',N'Упаковка',N'Упаковочная линия',0.5),
(2,1,N'Заготовка',N'Раскрой и обработка',N'Форматно-раскроечный станок',3.0),(2,2,N'Сборка',N'Сборка мебели',N'Сборочный стол',4.0),
(2,3,N'Тестирование',N'Контроль качества',N'Испытательный стенд',1.0),(2,4,N'Упаковка',N'Упаковка',N'Упаковочная линия',1.0),
(3,1,N'Заготовка',N'Раскрой и обработка',N'Форматно-раскроечный станок',0.5),(3,2,N'Сборка',N'Сборка мебели',N'Сборочный стол',1.0),
(3,3,N'Тестирование',N'Контроль качества',N'Испытательный стенд',0.2),(3,4,N'Упаковка',N'Упаковка',N'Упаковочная линия',0.2),
(4,1,N'Заготовка',N'Раскрой и обработка',N'Форматно-раскроечный станок',2.5),(4,2,N'Сборка',N'Сборка мебели',N'Сборочный стол',3.0),
(4,3,N'Тестирование',N'Контроль качества',N'Испытательный стенд',0.5),(4,4,N'Упаковка',N'Упаковка',N'Упаковочная линия',0.8);

INSERT INTO supplier(inn,name,phone,email,rating,payment_terms) VALUES
(N'7701234567',N'ООО «ЛесТорг»',N'+7 495 111-22-33',N'info@lestorg.ru',5,N'Постоплата 14 дней'),
(N'7802345678',N'АО «МебельКомплект»',N'+7 812 222-33-44',N'sales@mebelkomplekt.ru',4,N'Предоплата 50%'),
(N'5003456789',N'ООО «ТекстильПро»',N'+7 495 333-44-55',N'order@textilpro.ru',3,N'Постоплата 30 дней'),
(N'500100732259',N'ИП Сергеев А. В.',N'+7 916 555-66-77',N'sergeev@mail.ru',2,N'Предоплата 100%');
INSERT INTO supplier_material(supplier_id,material_id,lead_days,discount,min_qty,price) VALUES
(1,1,7,5,100,820),(1,2,10,3,20,3100),(1,3,7,0,50,760),(1,7,5,0,10,930),
(2,4,5,0,200,24),(2,5,14,10,50,420),(2,6,21,5,10,1750),(2,3,10,2,40,790),(2,8,3,0,100,17),
(3,9,7,0,20,500),(3,10,10,5,10,610),(3,8,5,3,50,18),
(4,1,3,0,20,880),(4,7,2,0,5,990),(4,8,2,0,30,20);

INSERT INTO equipment(inv_number,model,type,specs,start_date,status,maintenance_days,next_maintenance) VALUES
(N'EQ-001',N'Panhans 690',N'Форматно-раскроечный станок',N'Длина пиления 3200 мм, мощность 7,5 кВт','2019-03-15',N'в работе',90,'2027-01-20'),
(N'EQ-002',N'Biesse Rover',N'Станок с ЧПУ',N'3 оси, рабочее поле 3100×1300 мм','2020-06-01',N'в работе',60,'2026-12-24'),
(N'EQ-003',N'Hegner HKL',N'Кромкооблицовочный станок',N'Скорость подачи 12 м/мин','2018-09-10',N'в ремонте',90,'2026-12-01'),
(N'EQ-004',N'Mobil SB-5',N'Сборочный стол',N'Регулируемая высота, нагрузка до 500 кг','2021-02-20',N'в работе',180,'2027-03-10'),
(N'EQ-005',N'Стенд ST-2',N'Испытательный стенд',N'Испытание нагрузкой до 300 кг','2022-04-12',N'в работе',120,'2027-01-30'),
(N'EQ-006',N'Линия PL-10',N'Упаковочная линия',N'Плёнка ПВД, до 10 упаковок в час','2021-11-01',N'в работе',90,'2027-02-05'),
(N'EQ-007',N'Шлифовальный станок SH-3',N'Шлифовальный станок',N'Ширина обработки 1300 мм','2017-05-05',N'на ТО',90,'2026-12-18'),
(N'EQ-008',N'Пресс P-100',N'Пресс',N'Усилие 100 т','2012-01-10',N'списано',365,NULL);

-- Склады: остатки (основной склад / временный / склад брака)
INSERT INTO stock_balance(warehouse_id,material_id,quantity) VALUES
(1,1,260),(1,2,95),(1,3,180),(1,4,600),(1,5,160),(1,6,4),(1,7,22),(1,8,300),(1,9,12),(1,10,8),
(2,3,30),(2,8,50),(3,1,5),(3,5,10);

-- Закупки и приёмка
INSERT INTO purchase_order(supplier_id,material_id,quantity,order_date,status,unit_price) VALUES
(1,2,100,'2026-11-10',N'получен',3007.00),
(2,5,100,'2026-11-15',N'получен',378.00),
(1,1,200,'2026-11-25',N'частично получен',779.00),
(2,6,20,'2026-12-01',N'создан',1662.50),
(3,9,60,'2026-12-05',N'создан',500.00),
(2,3,150,'2026-11-18',N'получен',774.20),
(4,7,10,'2026-12-10',N'отменён',990.00),
(3,10,30,'2026-12-12',N'создан',579.50);
INSERT INTO purchase_receipt(order_id,warehouse_id,accepted,defective,receipt_date) VALUES
(1,1,100,0,'2026-11-18'),(2,1,90,10,'2026-11-25'),(2,1,10,0,'2026-12-02'),(3,1,120,5,'2026-12-03'),(6,1,150,0,'2026-11-26');

-- Производственные заказы во всех статусах
INSERT INTO production_order(client,product_id,quantity,priority,deadline,status,previous_status) VALUES
(N'ООО «Уют-Дом»',1,20,2,'2026-12-28',N'в работе',NULL),
(N'ИП Громов',2,5,1,'2026-12-23',N'на контроле качества',NULL),
(N'ООО «Отель Центральный»',4,30,1,'2027-01-20',N'запланирован',NULL),
(N'ЗАО «Офис-Плюс»',3,50,3,'2027-01-15',N'запланирован',NULL),
(N'ООО «Мебель-Маркет»',1,10,4,'2026-12-10',N'отгружен',NULL),
(N'Петрова Н. И.',2,2,3,'2026-12-30',N'приостановлен',N'запланирован'),
(N'ООО «Кафе Лето»',3,40,3,'2026-12-05',N'отменён',NULL),
(N'ООО «Гостиница Заря»',4,10,2,'2026-12-20',N'готов к отгрузке',NULL),
(N'Сидорова Е. А.',2,3,3,'2027-01-10',N'возврат на доработку',NULL);

INSERT INTO production_stage(order_id,operation_id,employee_id,equipment_id,status)
SELECT p.id, o.id,
  CASE o.seq WHEN 1 THEN 1 WHEN 2 THEN 3 WHEN 3 THEN 5 ELSE 6 END,
  CASE o.seq WHEN 1 THEN 1 WHEN 2 THEN 4 WHEN 3 THEN 5 ELSE 6 END,
  CASE WHEN p.status IN(N'на контроле качества',N'готов к отгрузке',N'отгружен') THEN N'выполнен'
       WHEN p.status=N'в работе' THEN CASE o.seq WHEN 1 THEN N'выполнен' WHEN 2 THEN N'в работе' ELSE N'ожидает' END
       ELSE N'ожидает' END
FROM production_order p JOIN tech_route t ON t.product_id=p.product_id JOIN tech_operation o ON o.route_id=t.id
ORDER BY p.id, o.seq;

-- Трудозатраты и работа оборудования по выполненным этапам
INSERT INTO work_log(stage_id,employee_id,work_date,hours)
SELECT s.id,s.employee_id,DATEADD(day,-7,CONVERT(date,GETDATE())),o.norm_hours*p.quantity
FROM production_stage s JOIN production_order p ON p.id=s.order_id JOIN tech_operation o ON o.id=s.operation_id WHERE s.status=N'выполнен';
INSERT INTO equipment_usage_log(stage_id,equipment_id,used_date,hours)
SELECT s.id,s.equipment_id,DATEADD(day,-7,CONVERT(date,GETDATE())),o.norm_hours*p.quantity
FROM production_stage s JOIN production_order p ON p.id=s.order_id JOIN tech_operation o ON o.id=s.operation_id WHERE s.status=N'выполнен';

-- Брак
INSERT INTO quality_defect(stage_id,quantity,description,decision,defect_date)
SELECT s.id,1,N'Скол кромки на дверце',N'списание','2026-12-15' FROM production_stage s JOIN tech_operation o ON o.id=s.operation_id WHERE s.order_id=2 AND o.seq=3;
INSERT INTO quality_defect(stage_id,quantity,description,decision,defect_date)
SELECT s.id,1,N'Перекос двери шкафа',N'переработка','2026-12-16' FROM production_stage s JOIN tech_operation o ON o.id=s.operation_id WHERE s.order_id=9 AND o.seq=2;
INSERT INTO quality_defect(stage_id,quantity,description,decision,defect_date)
SELECT s.id,2,N'Трещина в щите',N'списание','2026-12-01' FROM production_stage s JOIN tech_operation o ON o.id=s.operation_id WHERE s.order_id=5 AND o.seq=1;

ALTER TABLE purchase_order ENABLE TRIGGER ALL;
ALTER TABLE purchase_receipt ENABLE TRIGGER ALL;
ALTER TABLE production_order ENABLE TRIGGER ALL;
ALTER TABLE production_stage ENABLE TRIGGER ALL;
ALTER TABLE quality_defect ENABLE TRIGGER ALL;
ALTER TABLE equipment ENABLE TRIGGER ALL;
GO
