		-- ============================================================================
-- Итоговый проект (ЛР 7): 05_indexes_explain.sql
-- Подбор индексов и подтверждение эффекта через EXPLAIN ANALYZE
-- ============================================================================

DROP INDEX IF EXISTS idx_products_category_price;
DROP INDEX IF EXISTS idx_orders_user_status;
DROP INDEX IF EXISTS idx_order_items_product_id;
DROP INDEX IF EXISTS idx_products_attributes_gin;
ANALYZE;

-- ---- ПЛАНЫ ДО ИНДЕКСАЦИИ ----

-- 1. Фильтр каталога по категории, активности и цене
EXPLAIN ANALYZE
SELECT id, title, price
FROM products
WHERE category_id = 7 AND is_active = TRUE AND price BETWEEN 5000 AND 30000;

-- 2. История доставленных заказов конкретного пользователя
EXPLAIN ANALYZE
SELECT o.id, o.created_at, p.title, oi.quantity, oi.unit_price
FROM orders o
JOIN order_items oi ON oi.order_id = o.id
JOIN products p     ON p.id = oi.product_id
WHERE o.user_id = 150 AND o.status = 'delivered';

-- 3. Продажи по конкретному товару
EXPLAIN ANALYZE
SELECT product_id, SUM(quantity) AS total_sold, SUM(quantity * unit_price) AS revenue
FROM order_items
WHERE product_id = 42
GROUP BY product_id;

-- 4. Поиск по JSONB-атрибутам (@>)
EXPLAIN ANALYZE
SELECT id, title, price
FROM products
WHERE attributes @> '{"color": "black", "warranty_months": 24}'::jsonb;

-- ---- СОЗДАНИЕ ИНДЕКсов ----

CREATE INDEX idx_products_category_price
ON products (category_id, price) WHERE is_active = TRUE;

CREATE INDEX idx_orders_user_status
ON orders (user_id, status);

CREATE INDEX idx_order_items_product_id
ON order_items (product_id);

CREATE INDEX idx_products_attributes_gin
ON products USING GIN (attributes);

ANALYZE products;
ANALYZE orders;
ANALYZE order_items;

-- ---- ПЛАНЫ ПОСЛЕ ИНДЕКСАЦИИ ----

EXPLAIN ANALYZE
SELECT id, title, price
FROM products
WHERE category_id = 7 AND is_active = TRUE AND price BETWEEN 5000 AND 30000;

EXPLAIN ANALYZE
SELECT o.id, o.created_at, p.title, oi.quantity, oi.unit_price
FROM orders o
JOIN order_items oi ON oi.order_id = o.id
JOIN products p     ON p.id = oi.product_id
WHERE o.user_id = 150 AND o.status = 'delivered';

EXPLAIN ANALYZE
SELECT product_id, SUM(quantity) AS total_sold, SUM(quantity * unit_price) AS revenue
FROM order_items
WHERE product_id = 42
GROUP BY product_id;

EXPLAIN ANALYZE
SELECT id, title, price
FROM products
WHERE attributes @> '{"color": "black", "warranty_months": 24}'::jsonb;
