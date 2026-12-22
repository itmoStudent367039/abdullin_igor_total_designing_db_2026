SET search_path = abdullin_food, public;

CREATE OR REPLACE PROCEDURE insert_test_data(value integer)
LANGUAGE plpgsql SET search_path = abdullin_food, public AS $$
DECLARE
  n integer := value;
  clients uuid[] := '{}';
  couriers uuid[] := '{}';
  restaurants uuid[] := '{}';
  categories uuid[] := '{}';
  addresses uuid[] := '{}';
  products uuid[] := '{}';
  order_ids uuid[] := '{}';
  i integer;
  j integer;
  addr_id uuid;
  rest_id uuid;
  client_id_value uuid;
  courier_id_value uuid;
  cat_id uuid;
  prod_id uuid;
  oid uuid;
  dt timestamp;
  coefficient_value numeric(3,2) := 0.1;
  month_start date;
  delivery_count integer;
  commission_sum numeric;
BEGIN
  IF n IS NULL OR n <= 0 THEN RAISE EXCEPTION 'value must be a positive integer'; END IF;

  FOR i IN 1..n LOOP
    INSERT INTO client(login,password,phone_number)
    VALUES ('client_' || gen_random_uuid()::text, md5(random()::text), '+7' || lpad((floor(random()*10000000000)::bigint)::text,10,'0'))
    RETURNING client_id INTO client_id_value;
    clients := array_append(clients, client_id_value);

    INSERT INTO courier(fio,phone_number,status,hire_date,coefficient)
    VALUES ('Курьер ' || i, '+79' || lpad((floor(random()*1000000000)::bigint)::text,9,'0'),
      (enum_range(NULL::courier_status))[CASE WHEN i = 1 THEN 1 ELSE 2 END],
      current_date - (random()*180)::int, 0.1)
    RETURNING courier_id INTO courier_id_value;
    couriers := array_append(couriers, courier_id_value);

    INSERT INTO product_category(product_category_name) VALUES ('Категория ' || gen_random_uuid()::text)
    RETURNING product_category_id INTO cat_id;
    categories := array_append(categories, cat_id);

    INSERT INTO address(street,house_number,apartment_office)
    VALUES ('Улица ресторана ' || i, (i+1)::text, NULL)
    RETURNING address_id INTO addr_id;
    addresses := array_append(addresses, addr_id);
    INSERT INTO restaurant(restaurant_name,address_id,description,work_start,work_end,company_details,status)
    VALUES ('Ресторан ' || i, addr_id, 'Тестовый ресторан', '08:00','23:00','Тестовые реквизиты',
      (enum_range(NULL::restaurant_status))[1])
    RETURNING restaurant_id INTO rest_id;
    restaurants := array_append(restaurants, rest_id);
  END LOOP;

  FOR i IN 1..(4*n) LOOP
    INSERT INTO address(street,house_number,apartment_office)
    VALUES ('Улица клиента ' || i, (i+10)::text, (i+1)::text)
    RETURNING address_id INTO addr_id;
    addresses := array_append(addresses, addr_id);
    client_id_value := clients[((i-1)%n)+1];
    INSERT INTO client_address(client_id,address_id) VALUES (client_id_value,addr_id);
  END LOOP;

  FOR i IN 1..(5*n) LOOP
    rest_id := restaurants[((i-1)%n)+1];
    cat_id := categories[((i-1)%n)+1];
    INSERT INTO product(product_name,product_category_id,price,restaurant_id,status,description)
    VALUES ('Блюдо ' || i,cat_id,1000,rest_id,
      (enum_range(NULL::product_status))[1],'Тестовое блюдо')
    RETURNING product_id INTO prod_id;
    products := array_append(products,prod_id);
  END LOOP;

  FOR i IN 1..(5*n) LOOP
    dt := current_timestamp - (random()*180)::int * interval '1 day';
    client_id_value := clients[((i-1)%n)+1];
    courier_id_value := couriers[((i-1)%n)+1];
    rest_id := restaurants[((i-1)%n)+1];
    cat_id := categories[((i-1)%n)+1];
    addr_id := addresses[n + ((i-1)%(4*n)) + 1];
    prod_id := products[((i-1)%(5*n))+1];
    INSERT INTO "order"(courier_id,client_id,address_id,restaurant_id,order_timestamp,delivery_timestamp,
      order_amount,commission,total_amount,status,pay_status,description)
    VALUES (courier_id_value,client_id_value,addr_id,rest_id,dt,dt + interval '40 minutes',
      1000,100,1100,(enum_range(NULL::order_status))[4],(enum_range(NULL::order_pay_status))[2],
      'Тестовый заказ') RETURNING order_id INTO oid;
    order_ids := array_append(order_ids,oid);
    INSERT INTO order_structure(order_id,product_id,restaurant_id,quantity) VALUES (oid,prod_id,rest_id,1);
    INSERT INTO payment(order_id,payment_type,amount,transaction_id,transaction_timestamp,status)
    VALUES (oid,(enum_range(NULL::payment_type))[1],1100,'test-'||gen_random_uuid()::text,dt,
      (enum_range(NULL::payment_status))[1]);
    INSERT INTO review(client_id,review_timestamp,entity_id,entity_type,order_id,description,rating)
    VALUES (client_id_value,dt + interval '1 hour',oid,(enum_range(NULL::review_entity_type))[3],
      oid,'Тестовый отзыв',4);
  END LOOP;

  FOR j IN REVERSE 5..0 LOOP
    month_start := (date_trunc('month',current_date) - j*interval '1 month')::date;
    FOR i IN 1..n LOOP
      SELECT count(*), coalesce(sum(commission),0) INTO delivery_count, commission_sum
      FROM "order" WHERE courier_id = couriers[i] AND status = 'доставлен'
        AND order_timestamp >= month_start AND order_timestamp < month_start + interval '1 month';
      INSERT INTO courier_pay(year,month,courier_id,amount,coefficient_used)
      VALUES (extract(year FROM month_start)::int, extract(month FROM month_start)::int,
        couriers[i],round(coefficient_value * commission_sum,2),coefficient_value)
      ON CONFLICT (year,month,courier_id) DO NOTHING;
    END LOOP;
  END LOOP;
  FOR i IN 1..n LOOP
    SELECT count(*) INTO delivery_count FROM "order"
    WHERE courier_id = couriers[i] AND status = 'доставлен'
      AND order_timestamp >= date_trunc('month',current_date)
      AND order_timestamp < date_trunc('month',current_date) + interval '1 month';
    UPDATE courier SET coefficient = CASE WHEN delivery_count <= 150 THEN 0.1
      WHEN delivery_count <= 250 THEN 0.2 WHEN delivery_count <= 500 THEN 0.3 ELSE 0.5 END
    WHERE courier_id = couriers[i];
  END LOOP;
END;
$$;
