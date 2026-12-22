DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'inspector') THEN
    CREATE ROLE inspector LOGIN PASSWORD 'NetoSQL2025';
  ELSE
    ALTER ROLE inspector WITH LOGIN PASSWORD 'NetoSQL2025';
  END IF;
END;
$$;

GRANT USAGE ON SCHEMA abdullin_food TO inspector;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA abdullin_food TO inspector;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA abdullin_food TO inspector;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA abdullin_food TO inspector;
GRANT EXECUTE ON ALL PROCEDURES IN SCHEMA abdullin_food TO inspector;
DO $$
DECLARE item record;
BEGIN
  FOR item IN SELECT typname FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname = 'abdullin_food' AND t.typtype = 'e'
  LOOP
    EXECUTE format('GRANT USAGE ON TYPE abdullin_food.%I TO inspector', item.typname);
  END LOOP;
END;
$$;
GRANT USAGE ON SCHEMA exts TO inspector;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA exts TO inspector;
GRANT USAGE ON SCHEMA information_schema, pg_catalog TO inspector;
