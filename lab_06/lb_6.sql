-- ============================================================================
-- Лабораторная работа №6: Современные возможности PostgreSQL и оптимизация
-- СУБД: PostgreSQL 15+
-- ============================================================================

-- 0. Подготовка к повторному запуску (удаление создаваемых индексов)
DROP INDEX IF EXISTS idx_products_category_price;
DROP INDEX IF EXISTS idx_orders_user_status;
DROP INDEX IF EXISTS idx_order_items_product_id;
DROP INDEX IF EXISTS idx_products_attributes_gin;
DROP TABLE IF EXISTS products_bench;

-- Обновляем статистику планировщика перед замерами
ANALYZE;


-- ============================================================================
-- Задание 1. Добавление столбца JSONB и заполнение характеристиками
-- ============================================================================

ALTER TABLE products
ADD COLUMN IF NOT EXISTS attributes JSONB;

-- Наполняем характеристики в зависимости от категории товара
UPDATE products
SET attributes = CASE (category_id % 3)
    WHEN 0 THEN jsonb_build_object(
        'brand',           (ARRAY['Samsung', 'Apple', 'Xiaomi', 'Sony'])[1 + (id % 4)],
        'color',           (ARRAY['black', 'white', 'silver', 'blue'])[1 + (id % 4)],
        'memory_gb',       (ARRAY[64, 128, 256, 512])[1 + (id % 4)],
        'warranty_months', 24,
        'specs',           jsonb_build_object('nfc', true, '5g', (id % 2 = 0))
    )
    WHEN 1 THEN jsonb_build_object(
        'brand',    (ARRAY['Nike', 'Adidas', 'Zara', 'Uniqlo'])[1 + (id % 4)],
        'color',    (ARRAY['black', 'gray', 'navy', 'red'])[1 + (id % 4)],
        'size',     (ARRAY['S', 'M', 'L', 'XL'])[1 + (id % 4)],
        'material', (ARRAY['cotton', 'polyester', 'wool'])[1 + (id % 3)]
    )
    ELSE jsonb_build_object(
        'publisher', (ARRAY['Питер', 'Эксмо', 'МИФ', 'АСТ'])[1 + (id % 4)],
        'cover',     (ARRAY['hard', 'soft'])[1 + (id % 2)],
        'pages',     150 + (id % 450),
        'language',  'ru'
    )
END;


-- ============================================================================
-- Задание 2. Запросы к JSONB (операторы ->, ->>, @>)
-- ============================================================================

-- 2А. Извлечение отдельных полей операторами -> (как JSON) и ->> (как TEXT)
SELECT id,
       title,
       attributes ->> 'brand'          AS brand_text,
       attributes ->> 'color'          AS color_text,
       attributes -> 'specs'           AS specs_json,
       attributes -> 'specs' ->> 'nfc' AS has_nfc
FROM products
WHERE attributes ? 'specs'
LIMIT 10;

-- 2Б. Фильтрация товаров по вхождению JSON-фрагмента (оператор @>)
SELECT id,
       title,
       price,
       attributes ->> 'brand' AS brand,
       attributes ->> 'color' AS color
FROM products
WHERE attributes @> '{"color": "black", "warranty_months": 24}'::jsonb
ORDER BY price DESC
LIMIT 15;


-- ============================================================================
-- Задание 3. Анализ планов «тяжёлых» запросов ДО создания индексов
-- ============================================================================

-- Запрос 1: Поиск активных товаров конкретной категории в диапазоне цен
EXPLAIN ANALYZE
SELECT id, title, price
FROM products
WHERE category_id = 7
  AND is_active = TRUE
  AND price BETWEEN 5000 AND 30000;

-- Запрос 2: История доставленных заказов конкретного покупателя с составом
EXPLAIN ANALYZE
SELECT o.id AS order_id,
       o.created_at,
       p.title,
       oi.quantity,
       oi.unit_price
FROM orders o
JOIN order_items oi ON oi.order_id = o.id
JOIN products p     ON p.id = oi.product_id
WHERE o.user_id = 150
  AND o.status = 'delivered';

-- Запрос 3: Подсчёт общего объёма продаж по конкретному товару
EXPLAIN ANALYZE
SELECT product_id,
       SUM(quantity) AS total_sold,
       SUM(quantity * unit_price) AS total_revenue
FROM order_items
WHERE product_id = 42
GROUP BY product_id;


-- ============================================================================
-- Задание 4. Создание B-tree-индексов и повторный замер EXPLAIN ANALYZE
-- ============================================================================

-- Составной частичный B-tree индекс для каталога активных товаров
CREATE INDEX idx_products_category_price
ON products (category_id, price)
WHERE is_active = TRUE;

-- Составной B-tree индекс для фильтрации заказов пользователя по статусу
CREATE INDEX idx_orders_user_status
ON orders (user_id, status);

-- B-tree индекс на внешний ключ product_id в позициях заказов
CREATE INDEX idx_order_items_product_id
ON order_items (product_id);

ANALYZE products;
ANALYZE orders;
ANALYZE order_items;

-- Повторный замер Запроса 1 (ожидаем Index Scan / Bitmap Index Scan)
EXPLAIN ANALYZE
SELECT id, title, price
FROM products
WHERE category_id = 7
  AND is_active = TRUE
  AND price BETWEEN 5000 AND 30000;

-- Повторный замер Запроса 2
EXPLAIN ANALYZE
SELECT o.id AS order_id,
       o.created_at,
       p.title,
       oi.quantity,
       oi.unit_price
FROM orders o
JOIN order_items oi ON oi.order_id = o.id
JOIN products p     ON p.id = oi.product_id
WHERE o.user_id = 150
  AND o.status = 'delivered';

-- Повторный замер Запроса 3
EXPLAIN ANALYZE
SELECT product_id,
       SUM(quantity) AS total_sold,
       SUM(quantity * unit_price) AS total_revenue
FROM order_items
WHERE product_id = 42
GROUP BY product_id;


-- ============================================================================
-- Задание 5. Создание GIN-индекса по JSONB и проверка плана для @>
-- ============================================================================

-- План ДО создания GIN-индекса (Seq Scan по products)
EXPLAIN ANALYZE
SELECT id, title, price
FROM products
WHERE attributes @> '{"color": "black", "warranty_months": 24}'::jsonb;

-- Создаём GIN-индекс на столбец attributes
CREATE INDEX idx_products_attributes_gin
ON products USING GIN (attributes);

ANALYZE products;

-- План ПОСЛЕ создания GIN-индекса (Bitmap Index Scan по idx_products_attributes_gin)
EXPLAIN ANALYZE
SELECT id, title, price
FROM products
WHERE attributes @> '{"color": "black", "warranty_months": 24}'::jsonb;


-- ============================================================================
-- Задание 6. Демонстрация цены индексов: сравнение скорости массовой вставки
-- ============================================================================

-- Создаём тестовую копию структуры products для чистого бенчмарка вставки 50 000 строк
CREATE TABLE products_bench (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    seller_id   BIGINT NOT NULL,
    category_id BIGINT NOT NULL,
    title       TEXT NOT NULL,
    price       NUMERIC(12,2) NOT NULL,
    is_active   BOOLEAN NOT NULL DEFAULT TRUE,
    attributes  JSONB
);

-- Этап А: Массовая вставка 50 000 строк БЕЗ вторичных индексов
EXPLAIN ANALYZE
INSERT INTO products_bench (seller_id, category_id, title, price, is_active, attributes)
SELECT (g % 50) + 1,
       (g % 20) + 1,
       'Бенчмарк товар #' || g,
       (1000 + (g % 50000))::numeric(12,2),
       TRUE,
       jsonb_build_object('color', 'black', 'batch', g % 100, 'weight', g % 500)
FROM generate_series(1, 50000) AS g;

-- Очищаем таблицу и создаём набор вторичных индексов (B-tree + GIN)
TRUNCATE TABLE products_bench RESTART IDENTITY;

CREATE INDEX idx_bench_seller   ON products_bench (seller_id);
CREATE INDEX idx_bench_category ON products_bench (category_id, price);
CREATE INDEX idx_bench_title    ON products_bench (title);
CREATE INDEX idx_bench_attrs    ON products_bench USING GIN (attributes);

-- Этап Б: Массовая вставка тех же 50 000 строк С 4 вторичными индексами
EXPLAIN ANALYZE
INSERT INTO products_bench (seller_id, category_id, title, price, is_active, attributes)
SELECT (g % 50) + 1,
       (g % 20) + 1,
       'Бенчмарк товар #' || g,
       (1000 + (g % 50000))::numeric(12,2),
       TRUE,
       jsonb_build_object('color', 'black', 'batch', g % 100, 'weight', g % 500)
FROM generate_series(1, 50000) AS g;

-- Удаляем временную таблицу бенчмарка
DROP TABLE products_bench;
