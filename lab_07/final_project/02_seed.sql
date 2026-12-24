-- ============================================================================
-- Итоговый проект (ЛР 7): 02_seed.sql
-- Воспроизводимое детерминированное наполнение БД маркетплейса
-- ============================================================================

-- 1. Пользователи (1 200)
INSERT INTO users (full_name, email, phone, created_at)
SELECT 'Пользователь ' || g,
       'user' || g || '@marketplace.ru',
       '+7900' || lpad(g::text, 7, '0'),
       now() - ((1201 - g) * INTERVAL '6 hours')
FROM generate_series(1, 1200) AS g;

-- 2. Продавцы (50)
INSERT INTO sellers (user_id, store_name, description, created_at)
SELECT g,
       'Магазин ' || g,
       'Официальный партнёр площадки #' || g,
       now() - ((51 - g) * INTERVAL '3 days')
FROM generate_series(1, 50) AS g;

-- 3. Категории: 5 корневых + 20 дочерних (25)
INSERT INTO categories (parent_id, name) VALUES
    (NULL, 'Электроника'),
    (NULL, 'Одежда и обувь'),
    (NULL, 'Книги'),
    (NULL, 'Дом и сад'),
    (NULL, 'Спорт и отдых');

INSERT INTO categories (parent_id, name)
SELECT 1 + ((g - 1) % 5),
       (ARRAY[
           'Смартфоны', 'Куртки', 'Программирование', 'Посуда', 'Велосипеды',
           'Ноутбуки', 'Кроссовки', 'Фантастика', 'Освещение', 'Фитнес',
           'Наушники', 'Джинсы', 'Бизнес-литература', 'Текстиль', 'Туризм',
           'Планшеты', 'Футболки', 'История', 'Инструменты', 'Самокаты'
       ])[g]
FROM generate_series(1, 20) AS g;

-- 4. Товары (2 000) с JSONB-характеристиками
INSERT INTO products (seller_id, category_id, title, description, price, is_active, attributes, created_at)
SELECT 1 + ((g - 1) % 50),
       6 + ((g - 1) % 20),
       (ARRAY['Смартфон', 'Ноутбук', 'Куртка', 'Кроссовки', 'Книга', 'Наушники', 'Рюкзак', 'Лампа'])[1 + (g % 8)]
           || ' Модель #' || g,
       'Подробное описание товара #' || g,
       (500 + ((g * 373) % 99500))::numeric(12,2),
       (g % 10 <> 0),
       CASE ((6 + ((g - 1) % 20)) % 3)
           WHEN 0 THEN jsonb_build_object(
               'brand',           (ARRAY['Samsung', 'Apple', 'Xiaomi', 'Sony'])[1 + (g % 4)],
               'color',           (ARRAY['black', 'white', 'silver', 'blue'])[1 + (g % 4)],
               'memory_gb',       (ARRAY[64, 128, 256, 512])[1 + (g % 4)],
               'warranty_months', 24,
               'specs',           jsonb_build_object('nfc', true, '5g', (g % 2 = 0))
           )
           WHEN 1 THEN jsonb_build_object(
               'brand',    (ARRAY['Nike', 'Adidas', 'Zara', 'Uniqlo'])[1 + (g % 4)],
               'color',    (ARRAY['black', 'gray', 'navy', 'red'])[1 + (g % 4)],
               'size',     (ARRAY['S', 'M', 'L', 'XL'])[1 + (g % 4)],
               'material', (ARRAY['cotton', 'polyester', 'wool'])[1 + (g % 3)]
           )
           ELSE jsonb_build_object(
               'publisher', (ARRAY['Питер', 'Эксмо', 'МИФ', 'АСТ'])[1 + (g % 4)],
               'cover',     (ARRAY['hard', 'soft'])[1 + (g % 2)],
               'pages',     150 + (g % 450),
               'language',  'ru'
           )
       END,
       now() - ((2001 - g) * INTERVAL '3 hours')
FROM generate_series(1, 2000) AS g;

-- 5. Складские остатки (2 000)
INSERT INTO stock (product_id, quantity)
SELECT id, 10 + (id % 200)
FROM products;

-- 6. Адреса доставки (1 800, минимум 1 у каждого пользователя)
INSERT INTO addresses (user_id, city, street, house, apartment)
SELECT 1 + ((g - 1) % 1200),
       (ARRAY['Москва', 'Санкт-Петербург', 'Казань', 'Екатеринбург', 'Новосибирск'])[1 + (g % 5)],
       'ул. Центральная ' || (1 + (g % 100)),
       (1 + (g % 150))::text,
       (1 + (g % 200))::text
FROM generate_series(1, 1800) AS g;

-- 7. Корзины (800) и позиции корзин (2 400)
INSERT INTO carts (user_id)
SELECT g FROM generate_series(1, 800) AS g;

INSERT INTO cart_items (cart_id, product_id, quantity)
SELECT c.id,
       1 + ((c.id * 3 + n) % 2000),
       1 + ((c.id + n) % 3)
FROM carts c
CROSS JOIN generate_series(1, 3) AS n;

-- 8. Заказы (3 000)
INSERT INTO orders (user_id, status, total_amount, created_at)
SELECT 1 + ((g - 1) % 1200),
       (ARRAY['created', 'paid', 'shipped', 'delivered', 'cancelled'])[1 + (g % 5)],
       0.00,
       now() - ((3001 - g) * INTERVAL '2 hours')
FROM generate_series(1, 3000) AS g;

-- 9. Позиции заказов (6 000) с фиксацией исторической цены из products
INSERT INTO order_items (order_id, product_id, quantity, unit_price)
SELECT o.id,
       p.id,
       1 + ((o.id + n) % 4),
       p.price
FROM orders o
CROSS JOIN generate_series(1, 2) AS n
JOIN products p ON p.id = 1 + ((o.id * 7 + n * 13) % 2000);

-- Пересчёт итоговой суммы каждого заказа
UPDATE orders o
SET total_amount = sub.sum_amount
FROM (
    SELECT order_id, SUM(quantity * unit_price) AS sum_amount
    FROM order_items
    GROUP BY order_id
) sub
WHERE o.id = sub.order_id;

-- 10. Платежи (3 000, согласованы со статусами заказов)
INSERT INTO payments (order_id, amount, status, paid_at)
SELECT o.id,
       o.total_amount,
       CASE o.status
           WHEN 'paid'      THEN 'paid'
           WHEN 'shipped'   THEN 'paid'
           WHEN 'delivered' THEN 'paid'
           WHEN 'cancelled' THEN 'refunded'
           ELSE 'pending'
       END,
       CASE WHEN o.status IN ('paid', 'shipped', 'delivered')
            THEN o.created_at + INTERVAL '10 minutes'
            ELSE NULL
       END
FROM orders o;

-- 11. Доставки (1 800, только для оплаченных/отправленных/доставленных заказов)
INSERT INTO deliveries (order_id, address_id, delivery_status, delivery_date)
SELECT o.id,
       (SELECT MIN(a.id) FROM addresses a WHERE a.user_id = o.user_id),
       CASE o.status
           WHEN 'paid'      THEN 'processing'
           WHEN 'shipped'   THEN 'shipped'
           WHEN 'delivered' THEN 'delivered'
       END,
       CASE WHEN o.status = 'delivered'
            THEN (o.created_at + INTERVAL '3 days')::date
            ELSE NULL
       END
FROM orders o
WHERE o.status IN ('paid', 'shipped', 'delivered');

-- 12. Отзывы (2 500)
INSERT INTO reviews (user_id, product_id, score, comment, created_at)
SELECT 1 + ((g - 1) % 1200),
       1 + (((g - 1) * 7 + ((g - 1) / 1200)) % 2000),
       1 + (g % 5),
       'Комментарий к товару #' || g,
       now() - ((2501 - g) * INTERVAL '2 hours')
FROM generate_series(1, 2500) AS g;

-- Первичный расчёт денормализованного рейтинга товаров
UPDATE products p
SET rating = sub.avg_score
FROM (
    SELECT product_id, ROUND(AVG(score), 2) AS avg_score
    FROM reviews
    GROUP BY product_id
) sub
WHERE p.id = sub.product_id;

-- Контрольный подсчёт строк по таблицам
SELECT 'users' AS tbl, COUNT(*) FROM users
UNION ALL SELECT 'sellers', COUNT(*) FROM sellers
UNION ALL SELECT 'categories', COUNT(*) FROM categories
UNION ALL SELECT 'products', COUNT(*) FROM products
UNION ALL SELECT 'orders', COUNT(*) FROM orders
UNION ALL SELECT 'order_items', COUNT(*) FROM order_items
UNION ALL SELECT 'reviews', COUNT(*) FROM reviews;
