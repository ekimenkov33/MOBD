-- ============================================================================
-- Итоговый проект (ЛР 7): 03_logic.sql
-- Серверная логика: функции PL/pgSQL и триггеры
-- ============================================================================

-- 1. Функция атомарного оформления заказа с защитой от race condition (FOR UPDATE)
CREATE OR REPLACE FUNCTION place_order(
    p_user_id    BIGINT,
    p_product_id BIGINT,
    p_quantity   INTEGER
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_stock_qty  INTEGER;
    v_unit_price NUMERIC(12,2);
    v_is_active  BOOLEAN;
    v_order_id   BIGINT;
BEGIN
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RAISE EXCEPTION 'Количество товара должно быть больше нуля (передано: %)', p_quantity;
    END IF;

    SELECT price, is_active
    INTO v_unit_price, v_is_active
    FROM products
    WHERE id = p_product_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Товар с id = % не найден', p_product_id;
    END IF;
    IF NOT v_is_active THEN
        RAISE EXCEPTION 'Товар с id = % снят с продажи', p_product_id;
    END IF;

    SELECT quantity INTO v_stock_qty
    FROM stock
    WHERE product_id = p_product_id
    FOR UPDATE;

    IF v_stock_qty IS NULL OR v_stock_qty < p_quantity THEN
        RAISE EXCEPTION 'Недостаточно товара (id = %) на складе. Доступно: %, запрошено: %',
            p_product_id, COALESCE(v_stock_qty, 0), p_quantity;
    END IF;

    INSERT INTO orders (user_id, status, total_amount)
    VALUES (p_user_id, 'created', v_unit_price * p_quantity)
    RETURNING id INTO v_order_id;

    INSERT INTO order_items (order_id, product_id, quantity, unit_price)
    VALUES (v_order_id, p_product_id, p_quantity, v_unit_price);

    UPDATE stock
    SET quantity = quantity - p_quantity, updated_at = now()
    WHERE product_id = p_product_id;

    RETURN v_order_id;
END;
$$;

-- 2. Функция расчёта выручки продавца за период
CREATE OR REPLACE FUNCTION get_seller_revenue(
    p_seller_id  BIGINT,
    p_start_date TIMESTAMPTZ,
    p_end_date   TIMESTAMPTZ
)
RETURNS NUMERIC(14,2)
LANGUAGE plpgsql
AS $$
DECLARE
    v_total_revenue NUMERIC(14,2);
BEGIN
    IF p_start_date > p_end_date THEN
        RAISE EXCEPTION 'Дата начала (%) не может быть позже даты окончания (%)',
            p_start_date, p_end_date;
    END IF;

    SELECT COALESCE(SUM(oi.quantity * oi.unit_price), 0.00)
    INTO v_total_revenue
    FROM products p
    JOIN order_items oi ON oi.product_id = p.id
    JOIN orders o       ON o.id = oi.order_id
    WHERE p.seller_id = p_seller_id
      AND o.status IN ('paid', 'shipped', 'delivered')
      AND o.created_at BETWEEN p_start_date AND p_end_date;

    RETURN v_total_revenue;
END;
$$;

-- 3. Триггер аудита изменения цены товара
CREATE OR REPLACE FUNCTION log_product_price_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.price IS DISTINCT FROM OLD.price THEN
        INSERT INTO price_audit (product_id, old_price, new_price)
        VALUES (OLD.id, OLD.price, NEW.price);
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_product_price ON products;
CREATE TRIGGER trg_audit_product_price
AFTER UPDATE OF price ON products
FOR EACH ROW
EXECUTE FUNCTION log_product_price_change();

-- 4. Триггер поддержания денормализованного поля products.rating
CREATE OR REPLACE FUNCTION refresh_product_rating()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_target_product_id BIGINT;
BEGIN
    v_target_product_id := COALESCE(NEW.product_id, OLD.product_id);

    UPDATE products
    SET rating = (
        SELECT COALESCE(ROUND(AVG(score), 2), 0.00)
        FROM reviews
        WHERE product_id = v_target_product_id
    )
    WHERE id = v_target_product_id;

    RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_refresh_product_rating ON reviews;
CREATE TRIGGER trg_refresh_product_rating
AFTER INSERT OR UPDATE OF score OR DELETE ON reviews
FOR EACH ROW
EXECUTE FUNCTION refresh_product_rating();

-- ---- Проверки серверной логики ----
SELECT place_order(5, 2, 2) AS new_order_id;
-- SELECT place_order(5, 2, 1000000); -- Проверка отката и исключения при нехватке товара

SELECT s.id, s.store_name,
       get_seller_revenue(s.id, now() - INTERVAL '1 year', now()) AS revenue_last_year
FROM sellers s
WHERE s.id IN (1, 2, 3);

UPDATE products SET price = price + 500.00 WHERE id = 1;
SELECT * FROM price_audit ORDER BY id DESC LIMIT 5;

INSERT INTO reviews (user_id, product_id, score, comment)
VALUES (100, 10, 5, 'Отличный товар!')
ON CONFLICT (user_id, product_id) DO UPDATE SET score = EXCLUDED.score;
SELECT id, title, rating FROM products WHERE id = 10;
