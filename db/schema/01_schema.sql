CREATE SCHEMA IF NOT EXISTS abdullin_food;
SET search_path = abdullin_food, public;

CREATE TYPE restaurant_status AS ENUM ('активен','неактивен');
CREATE TYPE product_status AS ENUM ('доступно','нет_в_наличии','архив');
CREATE TYPE courier_status AS ENUM ('свободен','занят','на_доставке','уволен');
CREATE TYPE order_status AS ENUM ('создан','готовится','в_доставке','доставлен','отменён');
CREATE TYPE order_pay_status AS ENUM ('ожидает','оплачен','ошибка');
CREATE TYPE payment_status AS ENUM ('успех','ошибка','в_обработке');
CREATE TYPE payment_type AS ENUM ('карта','наличные','безнал');
CREATE TYPE review_entity_type AS ENUM ('блюдо','ресторан','заказ');

CREATE TABLE client (
 client_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(), login varchar(100) NOT NULL UNIQUE,
 password varchar(32) NOT NULL, phone_number varchar(20) NOT NULL UNIQUE
);
CREATE TABLE address (
 address_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(), street varchar(200) NOT NULL,
 house_number varchar(30) NOT NULL, apartment_office varchar(30)
);
CREATE TABLE client_address (
 client_id uuid NOT NULL REFERENCES client ON DELETE RESTRICT,
 address_id uuid NOT NULL REFERENCES address ON DELETE RESTRICT,
 PRIMARY KEY (client_id,address_id)
);
CREATE TABLE restaurant (
 restaurant_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(), restaurant_name varchar(150) NOT NULL,
 address_id uuid NOT NULL UNIQUE REFERENCES address ON DELETE RESTRICT,
 description text NOT NULL, work_start time NOT NULL, work_end time NOT NULL,
 company_details text NOT NULL, rating numeric(3,2) CHECK (rating BETWEEN 0 AND 5),
 status restaurant_status NOT NULL, CHECK (work_end > work_start), UNIQUE (restaurant_id,address_id)
);
CREATE TABLE courier (
 courier_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(), fio varchar(200) NOT NULL,
 phone_number varchar(20) NOT NULL UNIQUE, status courier_status NOT NULL,
 hire_date date NOT NULL, dismissal_date date,
 coefficient numeric(3,2) NOT NULL DEFAULT 0.1 CHECK (coefficient BETWEEN 0.1 AND 0.5),
 CHECK ((status = 'уволен' AND dismissal_date IS NOT NULL) OR (status <> 'уволен' AND dismissal_date IS NULL)),
 CHECK (dismissal_date IS NULL OR dismissal_date >= hire_date)
);
CREATE TABLE courier_pay (
 year integer NOT NULL CHECK (year BETWEEN 1 AND 9999), month integer NOT NULL CHECK (month BETWEEN 1 AND 12),
 courier_id uuid NOT NULL REFERENCES courier ON DELETE RESTRICT,
 amount numeric(14,2) NOT NULL CHECK (amount >= 0), coefficient_used numeric(3,2) NOT NULL CHECK (coefficient_used BETWEEN 0.1 AND 0.5),
 PRIMARY KEY (year,month,courier_id)
);
CREATE TABLE product_category (
 product_category_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(), product_category_name varchar(100) NOT NULL UNIQUE
);
CREATE TABLE product (
 product_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(), product_name varchar(150) NOT NULL,
 product_category_id uuid NOT NULL REFERENCES product_category ON DELETE RESTRICT,
 price numeric(12,2) NOT NULL CHECK (price >= 0), restaurant_id uuid NOT NULL REFERENCES restaurant ON DELETE RESTRICT,
 photo_url text, rating numeric(3,2) CHECK (rating BETWEEN 0 AND 5), status product_status NOT NULL, description text NOT NULL,
 UNIQUE (product_id,restaurant_id)
);
CREATE TABLE "order" (
 order_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(), courier_id uuid NOT NULL REFERENCES courier ON DELETE RESTRICT,
 client_id uuid NOT NULL REFERENCES client ON DELETE RESTRICT, address_id uuid NOT NULL,
 restaurant_id uuid NOT NULL REFERENCES restaurant ON DELETE RESTRICT,
 order_timestamp timestamp NOT NULL, delivery_timestamp timestamp,
 order_amount numeric(14,2) NOT NULL CHECK (order_amount >= 0),
 commission numeric(14,2) NOT NULL CHECK (commission = round(order_amount * 0.10,2)),
 total_amount numeric(14,2) NOT NULL CHECK (total_amount = order_amount + commission AND total_amount >= 1000),
 status order_status NOT NULL, pay_status order_pay_status NOT NULL DEFAULT 'ожидает', description text NOT NULL,
 FOREIGN KEY (client_id,address_id) REFERENCES client_address(client_id,address_id) ON DELETE RESTRICT,
 CHECK (delivery_timestamp IS NULL OR delivery_timestamp >= order_timestamp),
 CHECK ((status = 'доставлен') = (delivery_timestamp IS NOT NULL)),
 UNIQUE (order_id,client_id,restaurant_id), UNIQUE (order_id,restaurant_id), UNIQUE (order_id,client_id)
);
CREATE TABLE payment (
 payment_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(), order_id uuid NOT NULL REFERENCES "order" ON DELETE RESTRICT,
 payment_type payment_type NOT NULL, amount numeric(14,2) NOT NULL CHECK (amount > 0), transaction_id varchar(200) NOT NULL UNIQUE,
 transaction_timestamp timestamp NOT NULL, status payment_status NOT NULL,
 UNIQUE (payment_id,order_id)
);
CREATE UNIQUE INDEX payment_one_success_per_order ON payment(order_id) WHERE status = 'успех';
CREATE TABLE order_structure (
 order_id uuid NOT NULL, product_id uuid NOT NULL, restaurant_id uuid NOT NULL,
 quantity numeric(10,3) NOT NULL CHECK (quantity > 0), PRIMARY KEY(order_id,product_id),
 FOREIGN KEY(order_id,restaurant_id) REFERENCES "order"(order_id,restaurant_id) ON DELETE RESTRICT,
 FOREIGN KEY(product_id,restaurant_id) REFERENCES product(product_id,restaurant_id) ON DELETE RESTRICT
);

CREATE FUNCTION require_order_structure() RETURNS trigger
LANGUAGE plpgsql SET search_path = abdullin_food, public AS $$
DECLARE
  target_order_id uuid;
BEGIN
  IF TG_TABLE_NAME = 'order' THEN
    target_order_id := NEW.order_id;
  ELSE
    IF TG_OP <> 'INSERT' THEN
      target_order_id := OLD.order_id;
      IF EXISTS (SELECT 1 FROM "order" WHERE order_id = target_order_id)
         AND NOT EXISTS (SELECT 1 FROM order_structure WHERE order_id = target_order_id) THEN
        RAISE EXCEPTION 'order % must contain at least one product', target_order_id
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
    IF TG_OP <> 'DELETE' THEN
      target_order_id := NEW.order_id;
    ELSE
      RETURN NULL;
    END IF;
  END IF;

  IF EXISTS (SELECT 1 FROM "order" WHERE order_id = target_order_id)
     AND NOT EXISTS (SELECT 1 FROM order_structure WHERE order_id = target_order_id) THEN
    RAISE EXCEPTION 'order % must contain at least one product', target_order_id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NULL;
END;
$$;
CREATE CONSTRAINT TRIGGER order_requires_product
AFTER INSERT ON "order" DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION require_order_structure();
CREATE CONSTRAINT TRIGGER order_structure_requires_product
AFTER DELETE OR UPDATE ON order_structure DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION require_order_structure();

CREATE TABLE review (
 review_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(), client_id uuid NOT NULL,
 review_timestamp timestamp NOT NULL, entity_id uuid NOT NULL, entity_type review_entity_type NOT NULL,
 order_id uuid NOT NULL, description text NOT NULL, photo_url text, rating numeric(2,1) NOT NULL CHECK (rating BETWEEN 1 AND 5),
 FOREIGN KEY(order_id,client_id) REFERENCES "order"(order_id,client_id) ON DELETE RESTRICT,
 UNIQUE(order_id,entity_type,entity_id)
);

CREATE FUNCTION validate_payment() RETURNS trigger LANGUAGE plpgsql SET search_path = abdullin_food, public AS $$
DECLARE expected numeric; BEGIN
 SELECT total_amount INTO expected FROM "order" WHERE order_id=NEW.order_id;
 IF expected IS NULL OR NEW.amount <> expected THEN RAISE EXCEPTION 'payment amount must equal order total'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER payment_amount_check BEFORE INSERT OR UPDATE OF order_id,amount ON payment
 FOR EACH ROW EXECUTE FUNCTION validate_payment();

CREATE FUNCTION validate_review_target() RETURNS trigger LANGUAGE plpgsql SET search_path = abdullin_food, public AS $$
DECLARE valid_target boolean; BEGIN
 IF NEW.entity_type='заказ' THEN valid_target := NEW.entity_id=NEW.order_id;
 ELSIF NEW.entity_type='блюдо' THEN
  SELECT EXISTS (SELECT 1 FROM order_structure os WHERE os.order_id=NEW.order_id AND os.product_id=NEW.entity_id) INTO valid_target;
 ELSE
  SELECT EXISTS (SELECT 1 FROM "order" o WHERE o.order_id=NEW.order_id AND o.restaurant_id=NEW.entity_id) INTO valid_target;
 END IF;
 IF NOT valid_target THEN RAISE EXCEPTION 'review target must belong to the reviewed client order'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER review_target_check BEFORE INSERT OR UPDATE ON review FOR EACH ROW EXECUTE FUNCTION validate_review_target();

CREATE FUNCTION sync_order_pay_status() RETURNS trigger LANGUAGE plpgsql SET search_path = abdullin_food, public AS $$
DECLARE target_order uuid; derived order_pay_status; BEGIN
 target_order := CASE WHEN TG_OP='DELETE' THEN OLD.order_id ELSE NEW.order_id END;
 SELECT CASE WHEN bool_or(status='успех') THEN 'оплачен'::order_pay_status
             WHEN count(*)>0 AND bool_and(status='ошибка') THEN 'ошибка'::order_pay_status
             ELSE 'ожидает'::order_pay_status END INTO derived FROM payment WHERE order_id=target_order;
 UPDATE "order" SET pay_status=derived WHERE order_id=target_order;
 IF TG_OP='UPDATE' AND OLD.order_id<>NEW.order_id THEN
  SELECT CASE WHEN bool_or(status='успех') THEN 'оплачен'::order_pay_status
              WHEN count(*)>0 AND bool_and(status='ошибка') THEN 'ошибка'::order_pay_status
              ELSE 'ожидает'::order_pay_status END INTO derived FROM payment WHERE order_id=OLD.order_id;
  UPDATE "order" SET pay_status=derived WHERE order_id=OLD.order_id;
 END IF;
 RETURN NULL;
END $$;
CREATE TRIGGER payment_status_sync AFTER INSERT OR UPDATE OR DELETE ON payment
 FOR EACH ROW EXECUTE FUNCTION sync_order_pay_status();
