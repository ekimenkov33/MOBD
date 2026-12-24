-- ============================================================================
-- Лабораторная работа №5: Транзакции, целостность данных и серверная логика
-- СУБД: PostgreSQL 15+
-- ============================================================================

-- 0. Подготовка к повторному запуску (идемпотентность скрипта)
DROP TRIGGER IF EXISTS trg_audit_product_price ON products;
DROP TRIGGER IF EXISTS trg_refresh_product_rating ON reviews;

DROP FUNCTION IF EXISTS log_product_price_change();
DROP FUNCTION IF EXISTS refresh_product_rating();
DROP FUNCTION IF EXISTS place_order(BIGINT, BIGINT, INTEGER);
DROP FUNCTION IF EXISTS get_seller_revenue(BIGINT, TIMESTAMPTZ, TIMESTAMPTZ);

DROP TABLE IF EXISTS price_audit;

-- Добавляем денормализованное поле рейтинга в таблицу товаров, если его ещё нет
ALTER TABLE products
ADD COLUMN IF NOT EXISTS rating NUMERIC(3,2) NOT NULL DEFAULT 0.00;

-- Первичная инициализация рейтинга по уже существующим отзывам
UPDATE products p
SET rating = COALESCE(r.avg_score, 0.00)
FROM (
    SELECT product_id, ROUND(AVG(score), 2) AS avg_score
    FROM reviews
    GROUP BY product_id
) r
WHERE p.id = r.product_id;


-- ============================================================================
-- Задание 1. Демонстрация работы транзакций (BEGIN / COMMIT и ROLLBACK)
-- ============================================================================

-- 1А. Успешная транзакция (COMMIT): создание заказа и списание остатка
BEGIN;

WITH new_ord AS (
    INSERT INTO orders (user_id, status, total_amount)
    SELECT 1, 'new', price
    FROM products
    WHERE id = 1
    RETURNING id, total_amount
)
INSERT INTO order_items (order_id, product_id, quantity, unit_price)
SELECT id, 1, 1, total_amount
FROM new_ord;

UPDATE stock
SET quantity = quantity - 1,
    updated_at = now()
WHERE product_id = 1;

COMMIT;

-- Проверка зафиксированных изменений
SELECT id, user_id, status, total_amount, created_at
FROM orders
ORDER BY id DESC
LIMIT 1;


-- 1Б. Транзакция с намеренной ошибкой и откатом (ROLLBACK)
BEGIN;

-- Шаг 1: создаём заказ (эта команда внутри транзакции выполнится)
INSERT INTO orders (user_id, status, total_amount)
VALUES (1, 'new', 99999.00);

-- Проверяем, что в текущей сессии строка временно видна
SELECT COUNT(*) AS temp_orders_count FROM orders WHERE total_amount = 99999.00;

-- Шаг 2: имитируем ошибку бизнес-логики (попытка списать больше, чем есть на складе,
-- что нарушит ограничение CHECK (quantity >= 0), либо явный откат при обнаружении ошибки)
-- Выполняем откат всей транзакции:
ROLLBACK;

-- Проверка после ROLLBACK: тестовый заказ на 99999.00 не сохранился
SELECT COUNT(*) AS orders_after_rollback FROM orders WHERE total_amount = 99999.00;


-- ============================================================================
-- Задание 2. Функция на PL/pgSQL для атомарного оформления заказа
-- ============================================================================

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
    -- Проверка корректности входного количества
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RAISE EXCEPTION 'Количество товара должно быть больше нуля (передано: %)', p_quantity;
    END IF;

    -- Проверяем существование и активность товара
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

    -- Блокируем строку остатка (FOR UPDATE) для защиты от состояния гонки (race condition)
    SELECT quantity
    INTO v_stock_qty
    FROM stock
    WHERE product_id = p_product_id
    FOR UPDATE;

    IF v_stock_qty IS NULL OR v_stock_qty < p_quantity THEN
        RAISE EXCEPTION 'Недостаточно товара (id = %) на складе. Доступно: %, запрошено: %',
            p_product_id, COALESCE(v_stock_qty, 0), p_quantity;
    END IF;

    -- 1. Создаём заголовок заказа
    INSERT INTO orders (user_id, status, total_amount)
    VALUES (p_user_id, 'new', v_unit_price * p_quantity)
    RETURNING id INTO v_order_id;

    -- 2. Добавляем позицию заказа
    INSERT INTO order_items (order_id, product_id, quantity, unit_price)
    VALUES (v_order_id, p_product_id, p_quantity, v_unit_price);

    -- 3. Уменьшаем остаток на складе
    UPDATE stock
    SET quantity = quantity - p_quantity,
        updated_at = now()
    WHERE product_id = p_product_id;

    RETURN v_order_id;
END;
$$;

-- Тест 2А: Успешное оформление заказа (2 единицы товара id = 2 для пользователя id = 5)
SELECT product_id, quantity AS stock_before FROM stock WHERE product_id = 2;
SELECT place_order(5, 2, 2) AS created_order_id;
SELECT product_id, quantity AS stock_after FROM stock WHERE product_id = 2;

-- Тест 2Б: Попытка заказать 1 000 000 единиц (вызовет RAISE EXCEPTION и откатит изменения)
-- Раскомментируйте строку ниже для демонстрации исключения на защите:
-- SELECT place_order(5, 2, 1000000);


-- ============================================================================
-- Задание 3. Функция расчёта сводного показателя (выручка продавца за период)
-- ============================================================================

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

-- Пример вызова функции для продавца id = 1 за последний год
SELECT s.id,
       s.store_name,
       get_seller_revenue(s.id, now() - INTERVAL '1 year', now()) AS revenue_last_year
FROM sellers s
WHERE s.id IN (1, 2, 3);


-- ============================================================================
-- Задание 4. Триггер аудита изменения цены товара
-- ============================================================================

CREATE TABLE price_audit (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id BIGINT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
    old_price  NUMERIC(12,2) NOT NULL,
    new_price  NUMERIC(12,2) NOT NULL,
    changed_by TEXT NOT NULL DEFAULT current_user,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION log_product_price_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    -- Записываем в журнал только если цена действительно изменилась
    IF NEW.price IS DISTINCT FROM OLD.price THEN
        INSERT INTO price_audit (product_id, old_price, new_price)
        VALUES (OLD.id, OLD.price, NEW.price);
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_audit_product_price
AFTER UPDATE OF price ON products
FOR EACH ROW
EXECUTE FUNCTION log_product_price_change();

-- Тест триггера аудита: обновляем цену товара id = 1
UPDATE products
SET price = price + 500.00
WHERE id = 1;

SELECT * FROM price_audit ORDER BY id DESC LIMIT 5;


-- ============================================================================
-- Задание 5. Триггер поддержания денормализованного поля (рейтинг товара)
-- ============================================================================

CREATE OR REPLACE FUNCTION refresh_product_rating()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_target_product_id BIGINT;
BEGIN
    -- Поддержка INSERT, UPDATE и DELETE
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

CREATE TRIGGER trg_refresh_product_rating
AFTER INSERT OR UPDATE OF score OR DELETE ON reviews
FOR EACH ROW
EXECUTE FUNCTION refresh_product_rating();

-- Тест триггера рейтинга: смотрим рейтинг товара id = 10, добавляем отзыв и проверяем пересчёт
SELECT id, title, rating AS rating_before FROM products WHERE id = 10;

INSERT INTO reviews (user_id, product_id, score, comment)
VALUES (100, 10, 5, 'Отличный товар, быстрая доставка!')
ON CONFLICT (user_id, product_id) DO UPDATE SET score = EXCLUDED.score;

SELECT id, title, rating AS rating_after FROM products WHERE id = 10;
