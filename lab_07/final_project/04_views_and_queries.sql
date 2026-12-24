-- ============================================================================
-- Итоговый проект (ЛР 7): 04_views_and_queries.sql
-- Аналитические представления и набор SQL-запросов разной сложности
-- ============================================================================

-- ---- ПРЕДСТАВЛЕНИЯ (VIEW и MATERIALIZED VIEW) ----

-- 1. Каталог товаров для витрины
CREATE OR REPLACE VIEW v_product_catalog AS
SELECT p.id AS product_id,
       p.title,
       p.price,
       p.rating,
       p.is_active,
       c.name AS category,
       pc.name AS parent_category,
       s.store_name AS seller,
       st.quantity AS in_stock,
       COUNT(r.id) AS reviews_count
FROM products p
JOIN categories c       ON c.id = p.category_id
LEFT JOIN categories pc ON pc.id = c.parent_id
JOIN sellers s          ON s.id = p.seller_id
JOIN stock st           ON st.product_id = p.id
LEFT JOIN reviews r     ON r.product_id = p.id
GROUP BY p.id, c.name, pc.name, s.store_name, st.quantity;

-- 2. Сводка выручки продавцов (без отменённых заказов)
CREATE OR REPLACE VIEW v_seller_revenue AS
SELECT s.id AS seller_id,
       s.store_name,
       COUNT(DISTINCT o.id) AS orders_count,
       COALESCE(SUM(oi.quantity), 0) AS units_sold,
       COALESCE(SUM(oi.quantity * oi.unit_price), 0.00) AS revenue
FROM sellers s
LEFT JOIN products p     ON p.seller_id = s.id
LEFT JOIN order_items oi ON oi.product_id = p.id
LEFT JOIN orders o       ON o.id = oi.order_id AND o.status <> 'cancelled'
GROUP BY s.id, s.store_name;

-- 3. Статистика по веткам дерева категорий (с рекурсивным CTE)
CREATE OR REPLACE VIEW v_category_branch_stats AS
WITH RECURSIVE tree AS (
    SELECT id, parent_id, name, id AS root_id, name AS root_name
    FROM categories
    WHERE parent_id IS NULL
    UNION ALL
    SELECT c.id, c.parent_id, c.name, t.root_id, t.root_name
    FROM categories c
    JOIN tree t ON c.parent_id = t.id
)
SELECT t.root_id,
       t.root_name,
       COUNT(p.id) AS products_count,
       ROUND(AVG(p.price), 2) AS avg_price
FROM tree t
LEFT JOIN products p ON p.category_id = t.id
GROUP BY t.root_id, t.root_name;

-- 4. Материализованное представление для тяжёлых отчётов по продавцам
DROP MATERIALIZED VIEW IF EXISTS mv_seller_revenue;
CREATE MATERIALIZED VIEW mv_seller_revenue AS
SELECT * FROM v_seller_revenue;

-- Проверка обращений к представлениям
SELECT * FROM v_product_catalog WHERE is_active AND in_stock > 0 ORDER BY rating DESC, price LIMIT 10;
SELECT * FROM v_seller_revenue ORDER BY revenue DESC LIMIT 10;
SELECT * FROM v_category_branch_stats ORDER BY root_id;

-- ---- НАБОР ЗАПРОСОВ РАЗНОЙ СЛОЖНОСТИ ----

-- З1. Многотабличный JOIN + LEFT JOIN: заказы без доставки
SELECT o.id AS order_id, u.full_name, o.status, o.total_amount
FROM orders o
JOIN users u           ON u.id = o.user_id
LEFT JOIN deliveries d ON d.order_id = o.id
WHERE d.order_id IS NULL
ORDER BY o.created_at DESC
LIMIT 15;

-- З2. Агрегация + подзапрос: топ-продавцы с выручкой выше средней
SELECT seller_id, store_name, orders_count, revenue
FROM v_seller_revenue
WHERE revenue > (SELECT AVG(revenue) FROM v_seller_revenue)
ORDER BY revenue DESC;

-- З3. Коррелированный подзапрос + EXISTS: товары дороже средней цены своей категории,
--     которые хотя бы раз были доставлены
SELECT p.id, p.title, p.category_id, p.price
FROM products p
WHERE p.price > (
          SELECT AVG(p2.price)
          FROM products p2
          WHERE p2.category_id = p.category_id
      )
  AND EXISTS (
          SELECT 1
          FROM order_items oi
          JOIN orders o ON o.id = oi.order_id
          WHERE oi.product_id = p.id AND o.status = 'delivered'
      )
ORDER BY p.category_id, p.price DESC
LIMIT 15;

-- З4. Рекурсивный CTE: полный путь каждой категории в дереве
WITH RECURSIVE category_tree AS (
    SELECT id, parent_id, name, 0 AS level, name::text AS path
    FROM categories
    WHERE parent_id IS NULL
    UNION ALL
    SELECT c.id, c.parent_id, c.name, t.level + 1, t.path || ' > ' || c.name
    FROM categories c
    JOIN category_tree t ON c.parent_id = t.id
)
SELECT id, level, path FROM category_tree ORDER BY path;

-- З5. Оконные функции (ранжирование): Топ-3 самых дорогих активных товара в каждой категории
WITH ranked AS (
    SELECT c.name AS category,
           p.title,
           p.price,
           DENSE_RANK() OVER (PARTITION BY p.category_id ORDER BY p.price DESC) AS rnk
    FROM products p
    JOIN categories c ON c.id = p.category_id
    WHERE p.is_active = TRUE
)
SELECT category, rnk, title, price
FROM ranked
WHERE rnk <= 3
ORDER BY category, rnk, title;

-- З6. Оконные функции (нарастающий итог + LAG): помесячная динамика выручки площадки
WITH monthly AS (
    SELECT date_trunc('month', created_at)::date AS month,
           SUM(total_amount) AS month_revenue
    FROM orders
    WHERE status IN ('paid', 'shipped', 'delivered')
    GROUP BY 1
)
SELECT month,
       month_revenue,
       SUM(month_revenue) OVER (ORDER BY month) AS cumulative_revenue,
       LAG(month_revenue) OVER (ORDER BY month) AS prev_month_revenue,
       ROUND(
           100.0 * (month_revenue - LAG(month_revenue) OVER (ORDER BY month))
           / NULLIF(LAG(month_revenue) OVER (ORDER BY month), 0),
           2
       ) AS mom_growth_pct
FROM monthly
ORDER BY month;

-- З7. JSONB-запросы: извлечение полей (->, ->>) и фильтрация по фрагменту (@>)
SELECT id,
       title,
       price,
       attributes ->> 'brand'          AS brand,
       attributes ->> 'color'          AS color,
       attributes -> 'specs' ->> 'nfc' AS has_nfc
FROM products
WHERE attributes @> '{"color": "black", "warranty_months": 24}'::jsonb
ORDER BY price DESC
LIMIT 15;
