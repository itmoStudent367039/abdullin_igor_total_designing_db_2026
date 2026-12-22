# Протокол приёмки

Запускайте из корня репозитория в подготовленной базе PostgreSQL, где уже доступна функция `exts.uuid_generate_v4()`:

```sh
psql -v ON_ERROR_STOP=1 -f db/schema/01_schema.sql
psql -v ON_ERROR_STOP=1 -f db/schema/02_operations.sql
psql -v ON_ERROR_STOP=1 -f db/schema/03_test_data.sql
psql -v ON_ERROR_STOP=1 -f db/schema/grants.sql
```

## Жизненный цикл данных

```sql
CALL abdullin_food.insert_test_data(10);
SELECT 'client' AS table_name, count(*) FROM abdullin_food.client
UNION ALL SELECT 'courier', count(*) FROM abdullin_food.courier
UNION ALL SELECT 'restaurant', count(*) FROM abdullin_food.restaurant
UNION ALL SELECT 'address', count(*) FROM abdullin_food.address
UNION ALL SELECT 'product', count(*) FROM abdullin_food.product
UNION ALL SELECT 'order', count(*) FROM abdullin_food."order"
UNION ALL SELECT 'payment', count(*) FROM abdullin_food.payment
UNION ALL SELECT 'review', count(*) FROM abdullin_food.review;
CALL abdullin_food.erase_test_data();
CALL abdullin_food.erase_test_data();
```

Ожидаемое базовое количество записей: по 10 клиентов, курьеров, категорий и ресторанов, а также по 50 адресов, блюд, заказов, отзывов и платежей. Таблицы `client_address` и `order_structure` должны содержать корректные связи. В `courier_pay` должно быть по шесть помесячных записей для каждого созданного курьера.

## Операции и отчётность

```sql
CALL abdullin_food.insert_test_data(10);
SELECT * FROM abdullin_food.get_statistic();
CALL abdullin_food.courier_salary();
CALL abdullin_food.courier_salary();
SELECT * FROM abdullin_food.how_much_money;
SELECT count(*) FROM abdullin_food.restaurant;
CALL abdullin_food.erase_test_data();
```

После двух вызовов расчёта зарплаты для текущего месяца должна остаться одна запись о выплате на курьера. При повторных вызовах в этом месяце значение `coefficient_used` должно оставаться неизменным, хотя процедура обновляет `courier.coefficient` для следующего месяца. Статистика возвращает одну строку на ресторан и столбцы, предусмотренные контрактом. Финансовое представление возвращает непрерывный ряд месяцев с доставленными заказами в формате `YYYY-MM`.

## Отчёты и формулы расчёта зарплаты

`get_statistic()` возвращает одну строку на ресторан. В расчёт входят только доставленные заказы: `total_amount` и `avg_amount` вычисляются по `order.total_amount`; `best_product_name` определяется по сумме количеств в строках заказов; `best_user` — это логин клиента с наибольшим числом доставленных заказов. На подготовленном наборе из 10 ресторанов функция вернула 10 строк.

Контролируемый набор данных, изменения которого были отменены откатом транзакции, содержал три доставленных заказа одного ресторана и одного клиента; суммарные количества блюд в строках заказов составляли 9 и 3. Функция вернула блюдо с большим количеством, общую сумму 3 300, среднее значение 1 100 и логин этого клиента. Остальные рестораны также присутствовали в результате, а вычисляемые по заказам значения у них были NULL. При равенстве результатов допустим любой из вариантов.

Метаданные столбцов представления проверены через `information_schema.columns`: `year_month` имеет тип `text`, за ним следуют семь столбцов `numeric` (`sum_no_commission`, `sum_with_commission`, `commission`, `prev_commission`, `commission_diff`, `courier_pay`, `net_profit`). Строки используют формат `YYYY-MM`; для первого месяца `prev_commission` и `commission_diff` равны NULL. Для каждого следующего месяца комиссия равна разнице между общей суммой доставленных заказов и суммой заказов без комиссии; `prev_commission` — комиссия предыдущей строки, а `net_profit` — комиссия за вычетом выплат курьерам. Подготовленный набор данных вернул месяцы с 2026-06 по 2026-12. Например, для 2026-06 сумма без комиссии составила 1 000,00, с комиссией — 1 100,00, а комиссия — 100,00; для 2026-07 значения составили 10 000,00, 11 000,00, комиссию 1 000,00, предыдущую комиссию 100,00 и разницу комиссий 900,00. Набор из двух заказов с промежуточным месяцем, изменения которого были отменены откатом транзакции, подтвердил непрерывность периода: в пустом месяце суммы заказов и комиссия были равны нулю, а предыдущая комиссия ссылалась на первый месяц. `commission_diff` корректно равнялась нулю за вычетом предыдущей комиссии.

Записи о выплатах курьерам уникальны для сочетания года, месяца и курьера. Сумма зарплаты равна сохранённому месячному коэффициенту, умноженному на комиссии заказов, доставленных этим курьером. `courier_salary()` можно безопасно вызывать повторно в том же месяце: процедура повторно использует записанный за этот месяц `coefficient_used`, обновляет запись с тем же ключом выплаты и отдельно устанавливает коэффициент на следующий месяц: 0.1/0.2/0.3/0.5 для 0–150/151–250/251–500/>500 доставок. В транзакционной проверке после создания записи за текущий месяц изменили действующий коэффициент курьера, дважды вызвали процедуру и подтвердили, что сумма и коэффициент за существующий месяц остались согласованными. Во втором наборе данных, изменения которого отменили откатом транзакции, для пяти курьеров создали 0, 150, 151, 251 и 501 доставленный заказ; ожидаемые коэффициенты на следующий месяц — соответственно 0.1, 0.1, 0.2, 0.3 и 0.5. Отдельные проверки подтвердили, что работающий курьер без доставок получает нулевую выплату и коэффициент 0.1, а уволенный курьер без доставок получает нулевую выплату и сохраняет коэффициент 0.3.

Работу отзывов можно проверить, добавив несколько отзывов о блюдах, связанных с корректными заказами, проверив средний рейтинг, а затем удалив отзывы и убедившись, что среднее значение изменилось или стало NULL. Отзывы о заказах не меняют рейтинги блюд и ресторанов. `add_product` принимает название блюда, UUID категории, цену, UUID ресторана, URL фотографии, рейтинг, статус и описание; некорректные ссылки и отрицательная цена должны приводить к ошибке.

## Приёмочные проверки блюд и отзывов

Следующий блок выполняется на сгенерированных данных и отменяет изменения тестового набора откатом транзакции. Он проверяет создание блюда, отсутствующие ссылки, отрицательную цену, средний рейтинг, удаление и смену цели отзыва:

```sql
BEGIN;
DO $$
DECLARE
  rest uuid; cat uuid; p1 uuid; p2 uuid; oids uuid[]; clients uuid[]; target_review_id uuid;
BEGIN
  SELECT restaurant_id INTO rest FROM abdullin_food.restaurant LIMIT 1;
  SELECT product_category_id INTO cat FROM abdullin_food.product_category LIMIT 1;
  CALL abdullin_food.add_product('acceptance-product', cat, 25, rest, NULL, NULL, 'доступно', 'acceptance');
  BEGIN
    CALL abdullin_food.add_product('bad-category', gen_random_uuid(), 25, rest, NULL, NULL, 'доступно', 'acceptance');
    RAISE EXCEPTION 'missing category was accepted';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;
  BEGIN
    CALL abdullin_food.add_product('bad-restaurant', cat, 25, gen_random_uuid(), NULL, NULL, 'доступно', 'acceptance');
    RAISE EXCEPTION 'missing restaurant was accepted';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;
  BEGIN
    CALL abdullin_food.add_product('bad-price', cat, -1, rest, NULL, NULL, 'доступно', 'acceptance');
    RAISE EXCEPTION 'negative price was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  SELECT product_id INTO p1 FROM abdullin_food.product WHERE restaurant_id=rest ORDER BY product_name LIMIT 1;
  SELECT product_id INTO p2 FROM abdullin_food.product WHERE restaurant_id=rest AND product_id<>p1 ORDER BY product_name LIMIT 1;
  SELECT array_agg(x.order_id), array_agg(x.client_id) INTO oids, clients
  FROM (SELECT order_id,client_id FROM abdullin_food."order" WHERE restaurant_id=rest ORDER BY order_timestamp LIMIT 3) x;
  IF cardinality(oids)<3 OR p1 IS NULL OR p2 IS NULL THEN RAISE EXCEPTION 'fixture not available'; END IF;
  INSERT INTO abdullin_food.order_structure(order_id,product_id,restaurant_id,quantity)
  SELECT oids[i],p1,rest,1 FROM generate_subscripts(oids,1) i ON CONFLICT DO NOTHING;
  INSERT INTO abdullin_food.order_structure(order_id,product_id,restaurant_id,quantity)
  SELECT oids[i],p2,rest,1 FROM generate_subscripts(oids,1) i ON CONFLICT DO NOTHING;
  INSERT INTO abdullin_food.review(client_id,review_timestamp,entity_id,entity_type,order_id,description,rating)
  SELECT clients[i],clock_timestamp(),p1,'блюдо',oids[i],'acceptance',(i+2)::numeric FROM generate_subscripts(oids,1) i;
  IF (SELECT rating FROM abdullin_food.product WHERE product_id=p1)<>4 THEN RAISE EXCEPTION 'expected average 4'; END IF;
  DELETE FROM abdullin_food.review WHERE order_id=oids[1] AND entity_type='блюдо' AND entity_id=p1;
  IF (SELECT rating FROM abdullin_food.product WHERE product_id=p1)<>4.5 THEN RAISE EXCEPTION 'expected average 4.5'; END IF;
  DELETE FROM abdullin_food.review WHERE entity_type='блюдо' AND entity_id=p1;
  IF (SELECT rating FROM abdullin_food.product WHERE product_id=p1) IS NOT NULL THEN RAISE EXCEPTION 'expected NULL rating'; END IF;
  INSERT INTO abdullin_food.review(client_id,review_timestamp,entity_id,entity_type,order_id,description,rating)
  VALUES(clients[1],clock_timestamp(),p1,'блюдо',oids[1],'acceptance target update',3) RETURNING review_id INTO target_review_id;
  UPDATE abdullin_food.review SET entity_id=p2 WHERE review_id=target_review_id;
  IF (SELECT rating FROM abdullin_food.product WHERE product_id=p1) IS NOT NULL
     OR (SELECT rating FROM abdullin_food.product WHERE product_id=p2)<>3 THEN RAISE EXCEPTION 'both product targets were not refreshed'; END IF;
END $$;
ROLLBACK;
```

Этот набор проверен на подготовленной базе: блюдо было создано, ожидаемые ошибки возникли; рейтинги последовательно составили 4, 4,5 и NULL; после смены цели отзыва обновились рейтинги обоих блюд. Во второй транзакции отзыв перенесли с блюда на ресторан и подтвердили обновление обоих агрегатов, затем изменили отзыв о заказе и подтвердили, что агрегат ресторана не изменился.

## Проверки целостности

Проверка BR-7.14: в транзакции создание заказа до добавления позиции разрешено, если позиция добавлена до проверки отложенных ограничений. Пустой заказ и удаление последней позиции должны отклоняться. На уже сгенерированных данных это можно проверить так:

```sql
DO $$
DECLARE
  source_order abdullin_food."order"%ROWTYPE;
BEGIN
  SELECT * INTO STRICT source_order FROM abdullin_food."order" LIMIT 1;

  BEGIN
    INSERT INTO abdullin_food."order"(
      courier_id, client_id, address_id, restaurant_id, order_timestamp,
      delivery_timestamp, order_amount, commission, total_amount, status,
      pay_status, description
    ) VALUES (
      source_order.courier_id, source_order.client_id, source_order.address_id,
      source_order.restaurant_id, clock_timestamp(), NULL, 1000, 100, 1100,
      'создан', 'ожидает', 'empty-order acceptance check'
    );
    SET CONSTRAINTS ALL IMMEDIATE;
    RAISE EXCEPTION 'empty order was accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  BEGIN
    DELETE FROM abdullin_food.order_structure os
    WHERE os.order_id = source_order.order_id
      AND os.product_id = (
        SELECT only_line.product_id
        FROM abdullin_food.order_structure only_line
        WHERE only_line.order_id = source_order.order_id
        LIMIT 1
      );
    SET CONSTRAINTS ALL IMMEDIATE;
    RAISE EXCEPTION 'deleting the last order line was accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
END $$;
```

В каждой вложенной проверке ожидаемая ошибка `check_violation` откатывает только её подблок; тестовые данные снаружи остаются без изменений. Отдельно успешный путь проверяется генератором: он создаёт заказ и позицию в одной процедуре, после чего отложенное ограничение пропускает транзакцию.

Проверка этого правила выполнена 2026-12-22 в подготовленной базе `stroy26` внутри транзакции с последующим `ROLLBACK`: генерация `insert_test_data(10)` прошла с точными количествами; создание заказа и позиции до проверки ограничений прошло; фиксация заказа без позиции и удаление последней позиции завершились ожидаемым `check_violation`. В той же транзакции повторно проверены `erase_test_data`, генерация и очистка под ролью `inspector`, `get_statistic`, `courier_salary` (два вызова), `how_much_money` и чтение обоих каталогов. Все проверки прошли, исходные данные базы восстановлены откатом.

После проверки constraint triggers применены к схеме `stroy26` и архив `db/foodexpress_abdullin.backup` пересобран через `pg_dump -Fc -n abdullin_food -d stroy26`. `pg_restore --list` подтвердил custom-format архив, единственную прикладную схему `abdullin_food`, функцию `require_order_structure` и триггеры `order_requires_product` и `order_structure_requires_product`.

Проверки вставки и обновления с последующим откатом подтвердили отклонение дублирующихся логина/телефона клиента, адреса ресторана и связи клиента с адресом; рейтинга блюда вне диапазона, отрицательной цены, некорректных часов работы ресторана, коэффициента курьера и состояния увольнения; суммы заказа ниже минимума, неверной комиссии, времени доставки раньше времени заказа и адреса, не связанного с клиентом; нулевого количества в строке заказа, дублирующейся строки и строки с блюдом из другого ресторана; повторного идентификатора транзакции платежа, несовпадения суммы платежа и заказа и второй успешной оплаты; недопустимого рейтинга отзыва, дублирующегося отзыва и цели, которой нет в заказе; отрицательной или дублирующейся ежемесячной выплаты курьеру. Отдельный набор платежей подтвердил переход агрегированного статуса оплаты заказа от `ошибка` (все попытки завершились неудачей) к `ожидает` (одна попытка ожидает результата), а затем к `оплачен` (одна попытка успешна). Все проверки выполнялись в транзакциях, изменения которых были отменены.

## Проверка роли inspector и восстановление

Примените скрипт выдачи прав, затем подключитесь под ролью `inspector` и выполните приведённые выше вызовы для проверки жизненного цикла и отчётности, а также запросы:

```sql
SELECT * FROM information_schema.tables WHERE table_schema = 'abdullin_food';
SELECT * FROM pg_catalog.pg_tables WHERE schemaname = 'abdullin_food';
```

Чтобы проверить архив, выполните `pg_restore --list db/foodexpress_abdullin.backup`; восстановите его в подготовленную пустую базу с уже существующей схемой `exts`, примените права и повторите проверки для `inspector`.


Архив создали командой `pg_dump -Fc -n abdullin_food -d stroy26 -f db/foodexpress_abdullin.backup`. В выводе `pg_restore --list` присутствовали только схема `abdullin_food` и её объекты. Восстановление проверили в новой базе `abdullin_food_restore` после подготовки `exts` и `uuid-ossp`; команда `pg_restore --exit-on-error` завершилась успешно. После применения `grants.sql` роль `inspector` успешно очистила и сгенерировала данные, выполнила расчёт зарплат, запросила статистику и финансовое представление, прочитала оба каталога, добавила блюдо, вставила корректный отзыв о блюде и очистила тестовые данные.
