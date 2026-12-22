SET search_path = abdullin_food, public;

CREATE OR REPLACE PROCEDURE erase_test_data()
LANGUAGE plpgsql SET search_path = abdullin_food, public AS $$
BEGIN
  DELETE FROM review;
  DELETE FROM order_structure;
  DELETE FROM payment;
  DELETE FROM courier_pay;
  DELETE FROM "order";
  DELETE FROM client_address;
  DELETE FROM product;
  DELETE FROM restaurant;
  DELETE FROM courier;
  DELETE FROM product_category;
  DELETE FROM client;
  DELETE FROM address;
END;
$$;

CREATE OR REPLACE PROCEDURE add_product(
  p_product_name varchar,
  p_product_category_id uuid,
  p_price numeric,
  p_restaurant_id uuid,
  p_photo_url text,
  p_rating numeric,
  p_status product_status,
  p_description text
)
LANGUAGE plpgsql SET search_path = abdullin_food, public AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM product_category WHERE product_category_id = p_product_category_id) THEN
    RAISE EXCEPTION 'product category % does not exist', p_product_category_id USING ERRCODE = 'foreign_key_violation';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM restaurant WHERE restaurant_id = p_restaurant_id) THEN
    RAISE EXCEPTION 'restaurant % does not exist', p_restaurant_id USING ERRCODE = 'foreign_key_violation';
  END IF;
  INSERT INTO product(product_name, product_category_id, price, restaurant_id, photo_url, rating, status, description)
  VALUES (p_product_name, p_product_category_id, p_price, p_restaurant_id, p_photo_url, p_rating, p_status, p_description);
END;
$$;

CREATE OR REPLACE FUNCTION rating_change() RETURNS trigger
LANGUAGE plpgsql SET search_path = abdullin_food, public AS $$
DECLARE
  old_type review_entity_type;
  old_id uuid;
  new_type review_entity_type;
  new_id uuid;
BEGIN
  IF TG_OP <> 'INSERT' THEN old_type := OLD.entity_type; old_id := OLD.entity_id; END IF;
  IF TG_OP <> 'DELETE' THEN new_type := NEW.entity_type; new_id := NEW.entity_id; END IF;
  IF old_type = 'блюдо' AND (new_type IS DISTINCT FROM old_type OR new_id IS DISTINCT FROM old_id OR TG_OP = 'DELETE') THEN
    UPDATE product SET rating = (SELECT avg(rating) FROM review WHERE entity_type = 'блюдо' AND entity_id = old_id) WHERE product_id = old_id;
  END IF;
  IF old_type = 'ресторан' AND (new_type IS DISTINCT FROM old_type OR new_id IS DISTINCT FROM old_id OR TG_OP = 'DELETE') THEN
    UPDATE restaurant SET rating = (SELECT avg(rating) FROM review WHERE entity_type = 'ресторан' AND entity_id = old_id) WHERE restaurant_id = old_id;
  END IF;
  IF new_type = 'блюдо' THEN
    UPDATE product SET rating = (SELECT avg(rating) FROM review WHERE entity_type = 'блюдо' AND entity_id = new_id) WHERE product_id = new_id;
  ELSIF new_type = 'ресторан' THEN
    UPDATE restaurant SET rating = (SELECT avg(rating) FROM review WHERE entity_type = 'ресторан' AND entity_id = new_id) WHERE restaurant_id = new_id;
  END IF;
  RETURN NULL;
END;
$$;
CREATE TRIGGER review_rating_change AFTER INSERT OR UPDATE OR DELETE ON review
FOR EACH ROW EXECUTE FUNCTION rating_change();

CREATE OR REPLACE FUNCTION get_statistic()
RETURNS TABLE(restaurant_name varchar, best_product_name varchar, total_amount numeric, avg_amount numeric, best_user varchar)
LANGUAGE sql STABLE SET search_path = abdullin_food, public AS $$
  WITH delivered AS (
    SELECT o.order_id, o.restaurant_id, o.client_id, o.total_amount
    FROM "order" o WHERE o.status = 'доставлен'
  ), product_totals AS (
    SELECT d.restaurant_id, os.product_id, sum(os.quantity) AS quantity
    FROM delivered d JOIN order_structure os USING (order_id, restaurant_id)
    GROUP BY d.restaurant_id, os.product_id
  ), best_products AS (
    SELECT DISTINCT ON (pt.restaurant_id) pt.restaurant_id, p.product_name
    FROM product_totals pt JOIN product p USING (product_id)
    ORDER BY pt.restaurant_id, pt.quantity DESC
  ), user_totals AS (
    SELECT restaurant_id, client_id, count(*) AS orders_count
    FROM delivered GROUP BY restaurant_id, client_id
  ), best_users AS (
    SELECT DISTINCT ON (ut.restaurant_id) ut.restaurant_id, c.login
    FROM user_totals ut JOIN client c USING (client_id)
    ORDER BY ut.restaurant_id, ut.orders_count DESC
  ), totals AS (
    SELECT restaurant_id, sum(total_amount) AS total_amount, avg(total_amount) AS avg_amount
    FROM delivered GROUP BY restaurant_id
  )
  SELECT r.restaurant_name, bp.product_name, t.total_amount, t.avg_amount, bu.login
  FROM restaurant r LEFT JOIN best_products bp USING (restaurant_id)
  LEFT JOIN best_users bu USING (restaurant_id) LEFT JOIN totals t USING (restaurant_id);
$$;

CREATE OR REPLACE PROCEDURE courier_salary()
LANGUAGE plpgsql SET search_path = abdullin_food, public AS $$
DECLARE
  d date := date_trunc('month', current_date)::date;
  c record;
  next_coefficient numeric(3,2);
  coefficient_for_month numeric(3,2);
BEGIN
  FOR c IN
    SELECT cu.courier_id, cu.coefficient,
      count(o.order_id) AS deliveries,
      coalesce(sum(o.commission), 0) AS commissions
    FROM courier cu LEFT JOIN "order" o ON o.courier_id = cu.courier_id
      AND o.status = 'доставлен' AND o.order_timestamp >= d
      AND o.order_timestamp < (d + interval '1 month')
    GROUP BY cu.courier_id, cu.coefficient, cu.status
  LOOP
    SELECT cp.coefficient_used INTO coefficient_for_month
    FROM courier_pay cp
    WHERE cp.year = extract(year FROM d)::int
      AND cp.month = extract(month FROM d)::int
      AND cp.courier_id = c.courier_id;
    IF NOT FOUND THEN
      coefficient_for_month := c.coefficient;
    END IF;

    INSERT INTO courier_pay(year, month, courier_id, amount, coefficient_used)
    VALUES (extract(year FROM d)::int, extract(month FROM d)::int, c.courier_id,
      round(coefficient_for_month * c.commissions, 2), coefficient_for_month)
    ON CONFLICT (year, month, courier_id) DO UPDATE
      SET amount = EXCLUDED.amount, coefficient_used = EXCLUDED.coefficient_used;
    next_coefficient := CASE WHEN c.deliveries <= 150 THEN 0.1 WHEN c.deliveries <= 250 THEN 0.2
      WHEN c.deliveries <= 500 THEN 0.3 ELSE 0.5 END;
    UPDATE courier SET coefficient = next_coefficient WHERE courier_id = c.courier_id AND status <> 'уволен';
  END LOOP;
END;
$$;

CREATE OR REPLACE VIEW how_much_money AS
WITH RECURSIVE bounds AS (
  SELECT min(date_trunc('month', order_timestamp)::date) AS first_month,
         max(date_trunc('month', order_timestamp)::date) AS last_month
  FROM "order" WHERE status = 'доставлен'
), months(month_start, last_month) AS (
  SELECT first_month, last_month FROM bounds WHERE first_month IS NOT NULL
  UNION ALL SELECT (month_start + interval '1 month')::date, last_month
  FROM months WHERE month_start < last_month
), monthly_orders AS (
  SELECT date_trunc('month', order_timestamp)::date AS month_start,
    sum(order_amount)::numeric AS sum_no_commission, sum(total_amount)::numeric AS sum_with_commission
  FROM "order" WHERE status = 'доставлен' GROUP BY 1
), monthly_pay AS (
  SELECT make_date(year, month, 1) AS month_start, sum(amount)::numeric AS courier_pay
  FROM courier_pay GROUP BY 1
), measures AS (
  SELECT m.month_start, coalesce(o.sum_no_commission,0)::numeric AS sum_no_commission,
    coalesce(o.sum_with_commission,0)::numeric AS sum_with_commission,
    (coalesce(o.sum_with_commission,0) - coalesce(o.sum_no_commission,0))::numeric AS commission,
    coalesce(p.courier_pay,0)::numeric AS courier_pay
  FROM months m LEFT JOIN monthly_orders o USING (month_start) LEFT JOIN monthly_pay p USING (month_start)
), lagged AS (
  SELECT *, lag(commission) OVER (ORDER BY month_start) AS prev_commission FROM measures
)
SELECT to_char(month_start, 'YYYY-MM')::text AS year_month,
  sum_no_commission, sum_with_commission, commission, prev_commission,
  (commission - prev_commission)::numeric AS commission_diff,
  courier_pay, (commission - courier_pay)::numeric AS net_profit
FROM lagged;
