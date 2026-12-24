# Итоговый проект: База данных маркетплейса (PostgreSQL)

Комплексный проект реляционной базы данных для торговой площадки (маркетплейса), объединяющий проектирование схемы в 3НФ, детерминированное наполнение данными, серверную бизнес-логику (PL/pgSQL и триггеры), аналитические представления, работу с полуструктурированными данными (`JSONB`) и оптимизацию запросов с помощью индексов (`B-tree`, `GIN`).

## 1. Структура проекта

```text
final_project/
├── 01_schema.sql             # Завершённая DDL-схема в 3НФ (14 таблиц + ограничения)
├── 02_seed.sql               # Детерминированное наполнение данными + JSONB
├── 03_logic.sql              # Серверная логика: функции PL/pgSQL и триггеры
├── 04_views_and_queries.sql  # Представления, аналитика, оконные функции, JSONB
├── 05_indexes_explain.sql    # Индексы B-tree / GIN и замеры EXPLAIN ANALYZE
├── marketplace_er.png        # Итоговая ER-диаграмма (14 таблиц)
└── README.md                 # Документация проекта
```

## 2. Архитектура и ER-диаграмма

Схема включает **14 таблиц**: 13 основных сущностей предметной области и таблицу аудита `price_audit`. Реализованы связи `1:1` (`stock`, `carts`, `payments`, `deliveries`), `1:N` (`users`, `sellers`, `addresses`, `reviews`), `M:N` через ассоциативные таблицы (`cart_items`, `order_items`) и иерархическая самоссылка в таблице `categories`.

![ER-диаграмма базы данных маркетплейса](./marketplace_er.png)

## 3. Словарь данных

### 1. `users` — Пользователи

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Суррогатный идентификатор пользователя |
| `full_name` | `TEXT` | `NOT NULL` | ФИО пользователя |
| `email` | `TEXT` | `NOT NULL`, `UNIQUE` | Электронная почта (логин) |
| `phone` | `VARCHAR(20)` | `UNIQUE` | Контактный телефон |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Дата и время регистрации |

### 2. `sellers` — Продавцы (магазины)

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор магазина |
| `user_id` | `BIGINT` | `NOT NULL`, `FK -> users(id) ON DELETE RESTRICT` | Владелец магазина |
| `store_name` | `TEXT` | `NOT NULL`, `UNIQUE` | Уникальное название магазина |
| `description` | `TEXT` | — | Описание магазина |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Дата регистрации магазина |

### 3. `categories` — Категории товаров

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор категории |
| `parent_id` | `BIGINT` | `FK -> categories(id) ON DELETE RESTRICT` | Родительская категория (`NULL` для корневых) |
| `name` | `TEXT` | `NOT NULL`, `UNIQUE` | Название категории |

### 4. `products` — Товары

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор товара |
| `seller_id` | `BIGINT` | `NOT NULL`, `FK -> sellers(id) ON DELETE RESTRICT` | Продавец товара |
| `category_id` | `BIGINT` | `NOT NULL`, `FK -> categories(id) ON DELETE RESTRICT` | Категория каталога |
| `title` | `TEXT` | `NOT NULL` | Наименование товара |
| `description` | `TEXT` | — | Описание товара |
| `price` | `NUMERIC(12,2)` | `NOT NULL`, `CHECK (price > 0)` | Текущая цена товара |
| `rating` | `NUMERIC(3,2)` | `NOT NULL`, `DEFAULT 0.00`, `CHECK (rating BETWEEN 0 AND 5)` | Денормализованный средний рейтинг (обновляется триггером) |
| `attributes` | `JSONB` | — | Гибкие характеристики товара (бренд, цвет, память, размер и т.д.) |
| `is_active` | `BOOLEAN` | `NOT NULL`, `DEFAULT TRUE` | Признак доступности к продаже |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Дата добавления карточки |

### 5. `stock` — Складские остатки (`1:1` с `products`)

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `product_id` | `BIGINT` | `PK`, `FK -> products(id) ON DELETE CASCADE` | Идентификатор товара |
| `quantity` | `INTEGER` | `NOT NULL`, `DEFAULT 0`, `CHECK (quantity >= 0)` | Доступный остаток на складе |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Время последнего обновления остатка |

### 6. `addresses` — Адреса доставки

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор адреса |
| `user_id` | `BIGINT` | `NOT NULL`, `FK -> users(id) ON DELETE CASCADE` | Пользователь-владелец адреса |
| `city` | `TEXT` | `NOT NULL` | Город |
| `street` | `TEXT` | `NOT NULL` | Улица |
| `house` | `TEXT` | `NOT NULL` | Номер дома |
| `apartment` | `TEXT` | — | Номер квартиры / офиса |

### 7. `carts` — Корзины (`1:1` с `users`)

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор корзины |
| `user_id` | `BIGINT` | `NOT NULL`, `UNIQUE`, `FK -> users(id) ON DELETE CASCADE` | Владелец корзины |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Дата создания корзины |

### 8. `cart_items` — Позиции корзины (`M:N` корзины ↔ товары)

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `cart_id` | `BIGINT` | `PK (часть 1)`, `FK -> carts(id) ON DELETE CASCADE` | Ссылка на корзину |
| `product_id` | `BIGINT` | `PK (часть 2)`, `FK -> products(id) ON DELETE CASCADE` | Ссылка на товар |
| `quantity` | `INTEGER` | `NOT NULL`, `CHECK (quantity > 0)` | Количество единиц в корзине |

### 9. `orders` — Заказы

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор заказа |
| `user_id` | `BIGINT` | `NOT NULL`, `FK -> users(id) ON DELETE RESTRICT` | Покупатель |
| `status` | `TEXT` | `NOT NULL`, `DEFAULT 'created'`, `CHECK (status IN (...))` | Статус (`created`, `paid`, `shipped`, `delivered`, `cancelled`) |
| `total_amount` | `NUMERIC(12,2)` | `NOT NULL`, `DEFAULT 0`, `CHECK (total_amount >= 0)` | Итоговая сумма заказа |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Дата оформления заказа |

### 10. `order_items` — Позиции заказа (`M:N` заказы ↔ товары)

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `order_id` | `BIGINT` | `PK (часть 1)`, `FK -> orders(id) ON DELETE CASCADE` | Ссылка на заказ |
| `product_id` | `BIGINT` | `PK (часть 2)`, `FK -> products(id) ON DELETE RESTRICT` | Ссылка на товар |
| `quantity` | `INTEGER` | `NOT NULL`, `CHECK (quantity > 0)` | Количество купленных единиц |
| `unit_price` | `NUMERIC(12,2)` | `NOT NULL`, `CHECK (unit_price > 0)` | Историческая цена на момент покупки |

### 11. `payments` — Платежи (`1:1` с `orders`)

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор платежа |
| `order_id` | `BIGINT` | `NOT NULL`, `UNIQUE`, `FK -> orders(id) ON DELETE CASCADE` | Оплачиваемый заказ |
| `amount` | `NUMERIC(12,2)` | `NOT NULL`, `CHECK (amount > 0)` | Сумма платежа |
| `status` | `TEXT` | `NOT NULL`, `DEFAULT 'pending'`, `CHECK (status IN (...))` | Статус (`pending`, `paid`, `failed`, `refunded`) |
| `paid_at` | `TIMESTAMPTZ` | — | Время фактической оплаты |

### 12. `deliveries` — Доставки (`1:1` с `orders`)

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор доставки |
| `order_id` | `BIGINT` | `NOT NULL`, `UNIQUE`, `FK -> orders(id) ON DELETE CASCADE` | Доставляемый заказ |
| `address_id` | `BIGINT` | `NOT NULL`, `FK -> addresses(id) ON DELETE RESTRICT` | Адрес доставки |
| `delivery_status` | `TEXT` | `NOT NULL`, `DEFAULT 'processing'`, `CHECK (...)` | Статус (`processing`, `shipped`, `delivered`, `cancelled`) |
| `delivery_date` | `DATE` | — | Дата вручения |

### 13. `reviews` — Отзывы

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор отзыва |
| `user_id` | `BIGINT` | `NOT NULL`, `FK -> users(id) ON DELETE CASCADE` | Автор отзыва |
| `product_id` | `BIGINT` | `NOT NULL`, `FK -> products(id) ON DELETE CASCADE` | Оцениваемый товар |
| `score` | `INTEGER` | `NOT NULL`, `CHECK (score BETWEEN 1 AND 5)` | Оценка от 1 до 5 |
| `comment` | `TEXT` | — | Текст отзыва |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Дата публикации |
| — | `UNIQUE` | `(user_id, product_id)` | Один пользователь — один отзыв на товар |

### 14. `price_audit` — Журнал аудита изменения цен

| Столбец | Тип | Ограничения | Назначение |
| ----- | ----- | ----- | ----- |
| `id` | `BIGINT` | `PK`, `IDENTITY` | Идентификатор записи аудита |
| `product_id` | `BIGINT` | `NOT NULL`, `FK -> products(id) ON DELETE CASCADE` | Товар, у которого изменилась цена |
| `old_price` | `NUMERIC(12,2)` | `NOT NULL` | Прежняя цена |
| `new_price` | `NUMERIC(12,2)` | `NOT NULL` | Новая цена |
| `changed_by` | `TEXT` | `NOT NULL`, `DEFAULT current_user` | Пользователь БД, внёсший изменение |
| `changed_at` | `TIMESTAMPTZ` | `NOT NULL`, `DEFAULT now()` | Время изменения цены |

## 4. Обоснование проектных решений

* **Нормализация (3НФ) и контролируемая денормализация:** базовая схема приведена к 3НФ (устранены транзитивные зависимости и аномалии обновления). Для ускорения витрины и отчётности осознанно добавлены два денормализованных поля — `orders.total_amount` и `products.rating`, согласованность которых поддерживается на уровне БД.
* **Ключи и типы данных:** для основных сущностей выбраны суррогатные ключи `BIGINT GENERATED ALWAYS AS IDENTITY`, а для ассоциативных таблиц (`cart_items`, `order_items`) — составные ключи. Денежные суммы хранятся в `NUMERIC(12,2)` для исключения погрешностей округления, а разнородные характеристики товаров — в `JSONB`.
* **Серверная логика (`03_logic.sql`):**
  * `place_order(...)` атомарно оформляет заказ, используя пессимистическую блокировку `SELECT ... FOR UPDATE` на таблице `stock` для защиты от состояния гонки (*race condition*).
  * `get_seller_revenue(...)` рассчитывает выручку продавца за период только по подтверждённым статусам заказов (`paid`, `shipped`, `delivered`).
  * Триггеры `trg_audit_product_price` и `trg_refresh_product_rating` автоматически ведут журнал цен и пересчитывают рейтинг товара при изменении отзывов.
* **Представления и аналитика (`04_views_and_queries.sql`):** созданы представления `v_product_catalog`, `v_seller_revenue`, `v_category_branch_stats` (на базе рекурсивного CTE) и материализованное представление `mv_seller_revenue`, а также запросы с оконными функциями (`DENSE_RANK`, нарастающий итог, `LAG`) и операторами `JSONB` (`->`, `->>`, `@>`).
* **Индексация и замеры `EXPLAIN ANALYZE` (`05_indexes_explain.sql`):**

| Запрос | План ДО индексации | Созданный индекс | План ПОСЛЕ индексации |
| ----- | ----- | ----- | ----- |
| Фильтр каталога по категории, активности и цене | `Seq Scan on products` | `idx_products_category_price` (составной частичный B-tree) | `Index Scan using idx_products_category_price` |
| История доставленных заказов пользователя | `Seq Scan on orders` + `Hash Join` | `idx_orders_user_status` (составной B-tree) | `Index Scan using idx_orders_user_status` + `Nested Loop` |
| Продажи по конкретному товару (`product_id`) | `Seq Scan on order_items` | `idx_order_items_product_id` (B-tree на FK) | `Bitmap Index Scan` + `Bitmap Heap Scan` |
| Поиск по `JSONB`-атрибутам (`@>`) | `Seq Scan on products` | `idx_products_attributes_gin` (`USING GIN`) | `Bitmap Index Scan using idx_products_attributes_gin` |

## 5. Инструкция по развёртыванию

Требуется **PostgreSQL 15+** и клиент `psql` или **DBeaver CE**. Скрипты выполняются последовательно в созданной базе данных `marketplace`:

```bash
psql -U postgres -d marketplace -f final_project/01_schema.sql
psql -U postgres -d marketplace -f final_project/02_seed.sql
psql -U postgres -d marketplace -f final_project/03_logic.sql
psql -U postgres -d marketplace -f final_project/04_views_and_queries.sql
psql -U postgres -d marketplace -f final_project/05_indexes_explain.sql
```

При запуске в **DBeaver CE** откройте каждый файл по порядку (`01_schema.sql` → `05_indexes_explain.sql`) и выполните целиком сочетанием `Alt + X`.