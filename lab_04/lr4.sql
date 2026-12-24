-- ЛР 4. Оконные функции и аналитика данных
-- PostgreSQL. База marketplace. Запросы не изменяют данные.
-- Выручка: стоимость позиций неотменённых заказов, как в ЛР 3.

-- 1. Ранжирование товаров внутри категории
SELECT c.name AS "Категория", p.title AS "Товар", p.price AS "Цена",
       ROW_NUMBER() OVER (PARTITION BY p.category_id ORDER BY p.price DESC, p.id) AS "Номер строки",
       RANK() OVER w AS "Ранг", DENSE_RANK() OVER w AS "Плотный ранг"
FROM products p JOIN categories c ON c.id = p.category_id
WINDOW w AS (PARTITION BY p.category_id ORDER BY p.price DESC)
ORDER BY c.name, p.price DESC, p.id;

-- 1а. Демонстрация одинаковых цен без изменения каталога
SELECT price, ROW_NUMBER() OVER (ORDER BY price DESC, id) AS rn,
       RANK() OVER (ORDER BY price DESC) AS rnk,
       DENSE_RANK() OVER (ORDER BY price DESC) AS dense_rnk
FROM (VALUES (1,10000),(2,8000),(3,8000),(4,5000),(5,3000)) AS t(id,price)
ORDER BY price DESC,id;

-- 2. Три самых дорогих товара каждой категории
WITH ranked_products AS (
    SELECT p.id, p.title, p.price, c.name AS category,
           ROW_NUMBER() OVER (PARTITION BY p.category_id ORDER BY p.price DESC, p.id) AS rn
    FROM products p JOIN categories c ON c.id = p.category_id
)
SELECT category AS "Категория", title AS "Товар", price AS "Цена", rn AS "Место"
FROM ranked_products WHERE rn <= 3 ORDER BY category, rn;

-- 3. Нарастающий итог выручки
WITH daily_revenue AS (
    SELECT o.created_at::date AS day, SUM(oi.quantity * oi.unit_price) AS revenue
    FROM orders o JOIN order_items oi ON oi.order_id = o.id
    WHERE o.status <> 'cancelled' GROUP BY o.created_at::date
)
SELECT day AS "Дата", revenue AS "Выручка за день",
       SUM(revenue) OVER (ORDER BY day ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS "Нарастающий итог"
FROM daily_revenue ORDER BY day;

-- 4. Доля выручки продавца в категории
WITH seller_category_revenue AS (
    SELECT c.id AS category_id, c.name AS category, s.id AS seller_id, s.store_name,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM sellers s JOIN products p ON p.seller_id = s.id
    JOIN categories c ON c.id = p.category_id
    JOIN order_items oi ON oi.product_id = p.id
    JOIN orders o ON o.id = oi.order_id
    WHERE o.status <> 'cancelled' GROUP BY c.id, c.name, s.id, s.store_name
)
SELECT category AS "Категория", store_name AS "Магазин", revenue AS "Выручка продавца",
       SUM(revenue) OVER w AS "Выручка категории",
       ROUND(100.0 * revenue / NULLIF(SUM(revenue) OVER w, 0), 2) AS "Доля, %"
FROM seller_category_revenue WINDOW w AS (PARTITION BY category_id)
ORDER BY category, revenue DESC;

-- 5. LAG и LEAD: сравнение соседних дат с заказами
WITH daily_revenue AS (
    SELECT o.created_at::date AS day, SUM(oi.quantity * oi.unit_price) AS revenue
    FROM orders o JOIN order_items oi ON oi.order_id = o.id
    WHERE o.status <> 'cancelled' GROUP BY o.created_at::date
), revenue_comparison AS (
    SELECT day, revenue, LAG(revenue) OVER (ORDER BY day) AS prev_revenue,
           LEAD(revenue) OVER (ORDER BY day) AS next_revenue
    FROM daily_revenue
)
SELECT day AS "Дата", revenue AS "Текущая выручка", prev_revenue AS "Предыдущая выручка",
       next_revenue AS "Следующая выручка", revenue - prev_revenue AS "Прирост",
       ROUND(100.0 * (revenue - prev_revenue) / NULLIF(prev_revenue, 0), 2) AS "Прирост, %"
FROM revenue_comparison ORDER BY day;

-- 6а. GROUP BY: одна строка на непустую категорию
SELECT c.name AS "Категория", COUNT(p.id) AS "Количество товаров",
       ROUND(AVG(p.price), 2) AS "Средняя цена"
FROM products p JOIN categories c ON c.id = p.category_id
GROUP BY c.id, c.name ORDER BY c.name;

-- 6б. Оконные функции: сохраняют каждый товар и статистику категории
SELECT c.name AS "Категория", p.title AS "Товар", p.price AS "Цена товара",
       COUNT(*) OVER w AS "Количество товаров", ROUND(AVG(p.price) OVER w, 2) AS "Средняя цена",
       ROUND(p.price - AVG(p.price) OVER w, 2) AS "Отклонение от средней"
FROM products p JOIN categories c ON c.id = p.category_id
WINDOW w AS (PARTITION BY p.category_id)
ORDER BY c.name, p.price DESC, p.id;
