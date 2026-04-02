-- ==========================================================
-- ПОЛНАЯ КОНСОЛИДИРОВАННАЯ СХЕМА БАЗЫ ДАННЫХ
-- Проект: SUOS Flang
-- Дата сборки: 2026-02-19
-- ==========================================================

-- Настройки для надежного выполнения скрипта
SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

-- 1. СХЕМЫ
CREATE SCHEMA IF NOT EXISTS "public";
COMMENT ON SCHEMA "public" IS 'standard public schema';

CREATE SCHEMA IF NOT EXISTS "extensions";
CREATE SCHEMA IF NOT EXISTS "graphql";
CREATE SCHEMA IF NOT EXISTS "_realtime";

-- Устанавливаем путь поиска схем
SET search_path TO public, extensions;

-- 2. РАСШИРЕНИЯ
CREATE EXTENSION IF NOT EXISTS "pg_graphql" WITH SCHEMA "graphql";
CREATE EXTENSION IF NOT EXISTS "pg_stat_statements" WITH SCHEMA "extensions";
CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";
CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";
CREATE EXTENSION IF NOT EXISTS "pg_cron";

-- 3. ТИПЫ
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'app_role') THEN
        CREATE TYPE "public"."app_role" AS ENUM (
            'admin',
            'manager',
            'employee'
        );
    END IF;
END$$;

-- 4. ТАБЛИЦЫ

-- Профили пользователей
CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "email" "text" NOT NULL,
    "full_name" "text" NOT NULL,
    "unit_id" "uuid",
    "manager_id" "uuid",
    "hire_date" "date",
    "avatar_url" "text",
    "position_id" "uuid",
    "status" TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive', 'terminated')),
    "calculation_method" TEXT DEFAULT 'system', -- 'system', 'working', 'calendar'
    "custom_working_days" INTEGER[] DEFAULT NULL,
    "work_hours_per_day" INTEGER DEFAULT 8,
    "labels" TEXT[] DEFAULT '{}',
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"()
);

-- Подразделения (отделы)
CREATE TABLE IF NOT EXISTS "public"."units" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "name" "text" NOT NULL,
    "type" "text",
    "manager_id" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "description" "text"
);

-- Должности
CREATE TABLE IF NOT EXISTS "public"."positions" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "name" "text" NOT NULL,
    "description" "text",
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"()
);

-- Типы отпусков
CREATE TABLE IF NOT EXISTS "public"."vacation_types" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "name" "text" NOT NULL,
    "color" "text",
    "affects_balance" boolean DEFAULT true,
    "requires_approval" boolean DEFAULT true,
    "is_active" boolean DEFAULT true,
    "is_admin_only" boolean DEFAULT false,
    "created_at" timestamp with time zone DEFAULT "now"()
);
COMMENT ON COLUMN "public"."vacation_types"."is_admin_only" IS 'Если true, тип отпуска виден и доступен только администраторам при создании заявки';

-- Роли пользователей
CREATE TABLE IF NOT EXISTS "public"."user_roles" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "role" "public"."app_role" DEFAULT 'employee'::"public"."app_role" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"()
);
COMMENT ON TABLE "public"."user_roles" IS 'Безопасное хранение ролей пользователей, отдельно от profiles';

-- Балансы отпусков
CREATE TABLE IF NOT EXISTS "public"."balances" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "year" integer NOT NULL,
    "total_days" numeric(10, 3) DEFAULT 0,
    "used_days" numeric(10, 3) DEFAULT 0,
    "admin_days" integer DEFAULT 0,
    "admin_days_used" integer DEFAULT 0,
    "carried_over_days" numeric(10, 3) DEFAULT 0,
    "pending_days" numeric(10, 3) DEFAULT 0,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"()
);

-- Заблокированные даты (праздники и т.д.)
CREATE TABLE IF NOT EXISTS "public"."blocked_dates" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "date" "date" NOT NULL,
    "reason" "text",
    "description" "text",
    "created_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"()
);

-- Шаблоны комментариев
CREATE TABLE IF NOT EXISTS "public"."comment_templates" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "role" "text",
    "type" "text",
    "template" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"(),
    CONSTRAINT "comment_templates_role_check" CHECK (("role" = ANY (ARRAY['manager'::"text", 'admin'::"text"]))),
    CONSTRAINT "comment_templates_type_check" CHECK (("type" = ANY (ARRAY['approval'::"text", 'rejection'::"text"])))
);

-- Системные настройки
CREATE TABLE IF NOT EXISTS "public"."system_settings" (
    "key" "text" PRIMARY KEY,
    "value" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"()
);

-- Логи аудита
CREATE TABLE IF NOT EXISTS "public"."audit_logs" (
    "id" "uuid" DEFAULT "gen_random_uuid"() PRIMARY KEY,
    "table_name" "text" NOT NULL,
    "record_id" "uuid" NOT NULL,
    "operation" "text" NOT NULL,
    "old_values" "jsonb",
    "new_values" "jsonb",
    "changed_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"()
);

-- Приглашения пользователей
CREATE TABLE IF NOT EXISTS "public"."invitations" (
    "email" "text" PRIMARY KEY,
    "created_at" timestamp with time zone DEFAULT "now"()
);
COMMENT ON TABLE "public"."invitations" IS 'Временное хранение email приглашенных пользователей для обхода ограничения регистрации';

-- История изменений заявок
CREATE TABLE IF NOT EXISTS "public"."leave_request_history" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "request_id" "uuid" NOT NULL,
    "changed_by" "uuid",
    "old_status" "text",
    "new_status" "text",
    "old_start_date" "date",
    "new_start_date" "date",
    "old_end_date" "date",
    "new_end_date" "date",
    "comment" "text",
    "created_at" timestamp with time zone DEFAULT "now"()
);

-- Заявки на отпуск
CREATE TABLE IF NOT EXISTS "public"."leave_requests" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "start_date" "date" NOT NULL,
    "end_date" "date" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text",
    "vacation_type_id" "uuid",
    "working_days" integer NOT NULL,
    "approved_by" "uuid",
    "approved_at" timestamp with time zone,
    "confirmed_by" "uuid",
    "confirmed_at" timestamp with time zone,
    "rejected_by" "uuid",
    "rejected_at" timestamp with time zone,
    "comments" "text",
    "rejection_reason" "text",
    "admin_notes" "text",
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "comment" "text",
    "is_negative_balance" boolean DEFAULT false,
    "balance_before" numeric(10, 3),
    "balance_after" numeric(10, 3),
    CONSTRAINT "leave_requests_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'confirmed'::"text", 'rejected'::"text", 'cancelled'::"text"]))),
    CONSTRAINT "valid_dates" CHECK (("end_date" >= "start_date"))
);

-- Уведомления
CREATE TABLE IF NOT EXISTS "public"."notifications" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "type" "text" NOT NULL,
    "title" "text" NOT NULL,
    "message" "text",
    "related_request_id" "uuid",
    "is_read" boolean DEFAULT false,
    "link" "text",
    "created_at" timestamp with time zone DEFAULT "now"()
);

-- 5. ИНДЕКСЫ
CREATE INDEX IF NOT EXISTS "idx_balances_user_year" ON "public"."balances" ("user_id", "year");
CREATE INDEX IF NOT EXISTS "idx_leave_requests_status" ON "public"."leave_requests" ("status");
CREATE INDEX IF NOT EXISTS "idx_leave_requests_user" ON "public"."leave_requests" ("user_id");
CREATE INDEX IF NOT EXISTS "idx_profiles_manager" ON "public"."profiles" ("manager_id");
CREATE INDEX IF NOT EXISTS "idx_profiles_unit" ON "public"."profiles" ("unit_id");
CREATE INDEX IF NOT EXISTS "idx_units_manager" ON "public"."units" ("manager_id");
CREATE INDEX IF NOT EXISTS "idx_profiles_position" ON "public"."profiles" ("position_id");

-- 6. ФУНКЦИИ

-- Помощник: Проверка роли пользователя
CREATE OR REPLACE FUNCTION "public"."has_role"("_user_id" "uuid", "_role" "text") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role::text = _role)
$$;

CREATE OR REPLACE FUNCTION "public"."has_role"("_user_id" "uuid", "_role" "public"."app_role") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
$$;

-- Помощник: Проверка активности сотрудника
CREATE OR REPLACE FUNCTION public.is_active_employee()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_status text;
BEGIN
  SELECT status INTO v_status FROM public.profiles WHERE id = auth.uid();
  IF v_status IS NULL THEN RETURN true; END IF;
  RETURN v_status = 'active';
END;
$$;

-- Расчет рабочих дней
CREATE OR REPLACE FUNCTION public.calculate_working_days(
    p_start_date date, 
    p_end_date date,
    p_user_id uuid DEFAULT NULL
) RETURNS integer
LANGUAGE plpgsql
SET search_path TO 'public'
AS $$
DECLARE
  v_days INT := 0;
  v_curr DATE := p_start_date;
  v_calc_method TEXT;
  v_working_days JSONB;
  v_user_calc_method TEXT;
  v_user_working_days INTEGER[];
BEGIN
  -- 1. Пытаемся взять индивидуальные настройки пользователя
  IF p_user_id IS NOT NULL THEN
    SELECT calculation_method, custom_working_days 
    INTO v_user_calc_method, v_user_working_days
    FROM public.profiles WHERE id = p_user_id;
  END IF;

  -- 2. Если у пользователя 'system' или нет настроек, берем глобальные
  IF v_user_calc_method IS NULL OR v_user_calc_method = 'system' THEN
    SELECT value #>> '{}' INTO v_calc_method FROM public.system_settings WHERE key = 'calculation_method';
    SELECT value INTO v_working_days FROM public.system_settings WHERE key = 'standard_working_days';
    
    -- Дефолты если совсем ничего нет
    IF v_calc_method IS NULL THEN v_calc_method := 'working'; END IF;
    IF v_working_days IS NULL THEN v_working_days := '[1, 2, 3, 4, 5]'::jsonb; END IF;
  ELSE
    v_calc_method := v_user_calc_method;
  END IF;

  WHILE v_curr <= p_end_date LOOP
    IF v_calc_method = 'calendar' THEN
      IF NOT EXISTS (SELECT 1 FROM public.blocked_dates WHERE date = v_curr) THEN
        v_days := v_days + 1;
      END IF;
    ELSE
      IF v_user_calc_method IS NOT NULL AND v_user_calc_method = 'working' THEN
        IF (EXTRACT(DOW FROM v_curr)::int = ANY(v_user_working_days)) AND 
           NOT EXISTS (SELECT 1 FROM public.blocked_dates WHERE date = v_curr) THEN
          v_days := v_days + 1;
        END IF;
      ELSE
        IF (SELECT (EXTRACT(DOW FROM v_curr)::int) = ANY(ARRAY(SELECT jsonb_array_elements_text(v_working_days)::int))) AND 
           NOT EXISTS (SELECT 1 FROM public.blocked_dates WHERE date = v_curr) THEN
          v_days := v_days + 1;
        END IF;
      END IF;
    END IF;
    v_curr := v_curr + INTERVAL '1 day';
  END LOOP;
  RETURN v_days;
END;
$$;

-- Создание уведомления при смене статуса заявки
CREATE OR REPLACE FUNCTION "public"."create_notification_on_status_change"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
  v_title TEXT; v_message TEXT; v_type TEXT;
BEGIN
  IF OLD.status IS DISTINCT FROM NEW.status THEN
    CASE NEW.status
      WHEN 'approved' THEN v_type := 'request_approved'; v_title := 'Одобрено менеджером'; v_message := 'Ожидается утверждение админом.';
      WHEN 'confirmed' THEN v_type := 'request_confirmed'; v_title := 'Отпуск утверждён'; v_message := 'Ваш отпуск утверждён!';
      WHEN 'rejected' THEN v_type := 'request_rejected'; v_title := 'Заявка отклонена'; v_message := 'Причина: ' || COALESCE(NEW.rejection_reason, '-');
      WHEN 'cancelled' THEN v_type := 'request_cancelled'; v_title := 'Заявка отменена'; v_message := 'Вы отменили заявку.';
      ELSE RETURN NEW;
    END CASE;
    
    INSERT INTO notifications (user_id, type, title, message, related_request_id)
    VALUES (NEW.user_id, v_type, v_title, v_message, NEW.id);
    
    IF NEW.status = 'approved' THEN
      INSERT INTO notifications (user_id, type, title, message, related_request_id, link)
      SELECT ur.user_id, 'request_approved', 'Требует утверждения', 'Новая заявка одобрена менеджером', NEW.id, '/admin/approvals'
      FROM user_roles ur
      WHERE ur.role = 'admin';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- Создание уведомления при создании новой заявки
CREATE OR REPLACE FUNCTION "public"."create_notification_on_new_request"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
  v_manager_id UUID;
  v_user_name TEXT;
BEGIN
  SELECT full_name, manager_id INTO v_user_name, v_manager_id
  FROM public.profiles WHERE id = NEW.user_id;

  IF v_manager_id IS NOT NULL THEN
    INSERT INTO notifications (user_id, type, title, message, related_request_id, link)
    VALUES (v_manager_id, 'info', 'Новая заявка на отпуск', v_user_name || ' создал новую заявку на отпуск.', NEW.id, '/approvals');
  END IF;

  RETURN NEW;
END;
$$;

-- Получение роли пользователя (SQL версия)
CREATE OR REPLACE FUNCTION "public"."get_user_role"("_user_id" "uuid") RETURNS "public"."app_role"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  SELECT role FROM public.user_roles WHERE user_id = _user_id LIMIT 1
$$;

-- Обработка нового пользователя (Security Definer)
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_admin_count INT;
  v_allow_public BOOLEAN;
  v_invited BOOLEAN;
  v_profile_exists BOOLEAN;
  v_role public.app_role;
  v_full_name TEXT;
BEGIN
  -- Проверяем, есть ли уже админы
  SELECT COUNT(*) INTO v_admin_count FROM public.user_roles WHERE role = 'admin';

  -- Если админов нет (первый запуск), разрешаем всё и делаем админом
  IF v_admin_count = 0 THEN
    v_role := 'admin'::public.app_role;
    v_full_name := COALESCE(NEW.raw_user_meta_data->>'full_name', 'Первый Администратор');
  ELSE
    -- Проверяем настройки, приглашения и существующие профили
    SELECT (COALESCE(value->>0, value::text))::boolean INTO v_allow_public 
    FROM public.system_settings WHERE key = 'allow_public_signup';
    
    IF v_allow_public IS NULL THEN v_allow_public := true; END IF;

    SELECT EXISTS (SELECT 1 FROM public.invitations WHERE email = NEW.email) INTO v_invited;
    SELECT EXISTS (SELECT 1 FROM public.profiles WHERE email = NEW.email) INTO v_profile_exists;

    -- Если регистрация ограничена, профиля нет и приглашения нет — блокируем
    IF NOT v_allow_public AND NOT v_profile_exists AND NOT v_invited THEN
      RAISE EXCEPTION 'Регистрация ограничена. Обратитесь к администратору для получения приглашения.';
    END IF;

    v_role := COALESCE((NEW.raw_user_meta_data->>'role')::public.app_role, 'employee'::public.app_role);
    v_full_name := COALESCE(NEW.raw_user_meta_data->>'full_name', 'Новый пользователь');
  END IF;

  -- Вставляем или обновляем профиль
  INSERT INTO public.profiles (id, email, full_name, unit_id, position_id, manager_id, hire_date)
  VALUES (
    NEW.id, NEW.email, v_full_name,
    (NEW.raw_user_meta_data->>'unit_id')::uuid,
    (NEW.raw_user_meta_data->>'position_id')::uuid,
    (NEW.raw_user_meta_data->>'manager_id')::uuid,
    (NEW.raw_user_meta_data->>'hire_date')::date
  )
  ON CONFLICT (email) DO UPDATE SET
    id = EXCLUDED.id,
    full_name = EXCLUDED.full_name,
    updated_at = NOW();
  
  -- Назначаем роль
  INSERT INTO public.user_roles (user_id, role)
  VALUES (NEW.id, v_role)
  ON CONFLICT (user_id, role) DO NOTHING;
  
  -- Если было приглашение, удаляем его
  DELETE FROM public.invitations WHERE email = NEW.email;
  
  RETURN NEW;
EXCEPTION
  WHEN OTHERS THEN RAISE;
END;
$$;

-- Логирование истории изменений в заявках
CREATE OR REPLACE FUNCTION "public"."log_leave_request_changes"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
BEGIN
  IF (OLD.status IS DISTINCT FROM NEW.status) OR 
     (OLD.start_date IS DISTINCT FROM NEW.start_date) OR
     (OLD.end_date IS DISTINCT FROM NEW.end_date) THEN
    INSERT INTO leave_request_history (
      request_id, changed_by, old_status, new_status, old_start_date, new_start_date, old_end_date, new_end_date, comment
    ) VALUES (
      NEW.id, auth.uid(), OLD.status, NEW.status, OLD.start_date, NEW.start_date, OLD.end_date, NEW.end_date,
      CASE WHEN OLD.status IS DISTINCT FROM NEW.status THEN 'Статус: ' || OLD.status || ' -> ' || NEW.status END
    );
  END IF;
  RETURN NEW;
END;
$$;

-- Обновление временной метки updated_at
CREATE OR REPLACE FUNCTION "public"."update_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;

-- 1. Функция инициализации баланса (расчет стажа за текущий год)
CREATE OR REPLACE FUNCTION public.initialize_balance_for_user(p_user_id UUID, p_year INT)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET "search_path" TO 'public'
AS $$
DECLARE
  v_hire_date DATE;
  v_accrual_rate NUMERIC;
  v_daily_rate NUMERIC;
  v_start_date DATE;
  v_end_date DATE;
  v_days_diff INT;
  v_initial_accrued NUMERIC(10,3) := 0;
  v_prev_balance RECORD;
  v_carry_over BOOLEAN;
  v_carry_amount NUMERIC(10,3) := 0;
BEGIN
  -- Получаем дату найма
  SELECT hire_date INTO v_hire_date FROM public.profiles WHERE id = p_user_id;
  
  -- Получаем настройки (ставка и перенос)
  SELECT (COALESCE(value->>0, value::text))::numeric INTO v_accrual_rate 
  FROM public.system_settings WHERE key = 'accrual_rate_year';
  IF v_accrual_rate IS NULL THEN v_accrual_rate := 28.0; END IF;
  v_daily_rate := v_accrual_rate / 365.0;

  SELECT (value::text = 'true') INTO v_carry_over FROM public.system_settings WHERE key = 'carry_over_unused_days';
  IF v_carry_over IS NULL THEN v_carry_over := true; END IF;

  -- 2. Если есть прошлый год, переносим остаток
  SELECT * INTO v_prev_balance FROM public.balances WHERE user_id = p_user_id AND year = p_year - 1;
  IF FOUND AND v_carry_over THEN
    v_carry_amount := (v_prev_balance.total_days + v_prev_balance.admin_days + COALESCE(v_prev_balance.carried_over_days, 0)) - v_prev_balance.used_days;
    IF v_carry_amount < 0 THEN v_carry_amount := 0; END IF;
  END IF;

  -- 3. Расчитываем начисления с начала текущего года до СЕГОДНЯ
  IF v_hire_date IS NOT NULL THEN
    -- Дата начала нчисления: либо 1 января этого года, либо дата найма (если она позже)
    v_start_date := GREATEST(v_hire_date, make_date(p_year, 1, 1));
    -- Дата окончания: текущая дата (но не позже конца года)
    v_end_date := LEAST(CURRENT_DATE, make_date(p_year, 12, 31));
    
    IF v_end_date >= v_start_date THEN
      v_initial_accrued := (v_end_date - v_start_date)::numeric * v_daily_rate;
    END IF;
  END IF;

  -- 4. Создаем или обновляем запись
  INSERT INTO public.balances (user_id, year, total_days, used_days, pending_days, admin_days, carried_over_days, updated_at)
  VALUES (p_user_id, p_year, v_initial_accrued, 0, 0, 0, v_carry_amount, NOW())
  ON CONFLICT (user_id, year) DO UPDATE SET 
    total_days = EXCLUDED.total_days, 
    updated_at = NOW()
  WHERE public.balances.total_days = 0; -- Обновляем только если баланс еще нулевой (инициализация)
END;
$$;


-- 2. Начисление отпускных дней (КРОН)
CREATE OR REPLACE FUNCTION public.accrue_vacation_days()
RETURNS void AS $$
DECLARE
  v_accrual_rate NUMERIC;
  v_year INT := EXTRACT(YEAR FROM CURRENT_DATE);
  v_user RECORD;
BEGIN
  -- Получаем ставку
  SELECT (COALESCE(value->>0, value::text))::numeric INTO v_accrual_rate FROM public.system_settings WHERE key = 'accrual_rate_year';
  IF v_accrual_rate IS NULL THEN v_accrual_rate := 28.0; END IF;

  FOR v_user IN SELECT id FROM public.profiles WHERE status != 'terminated' LOOP
    -- Если записи нет — инициализируем через новую функцию
    IF NOT EXISTS (SELECT 1 FROM public.balances WHERE user_id = v_user.id AND year = v_year) THEN
      PERFORM public.initialize_balance_for_user(v_user.id, v_year);
    ELSE
      -- Если есть — просто прибавляем дневную долю
      UPDATE public.balances 
      SET total_days = total_days + (v_accrual_rate / 365.0),
          updated_at = NOW()
      WHERE user_id = v_user.id AND year = v_year;
    END IF;
  END LOOP;
END;
$$ LANGUAGE plpgsql;

-- Пересчет снапшотов баланса для всех заявок пользователя (в хронологическом порядке)
CREATE OR REPLACE FUNCTION public.update_request_snapshots(p_user_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET "search_path" TO 'public'
AS $$
DECLARE
  v_req RECORD;
  v_current_total NUMERIC(10,3);
  v_carried_over NUMERIC(10,3);
  v_admin_days NUMERIC(10,3);
  v_running_used NUMERIC(10,3) := 0;
  v_accrual_rate NUMERIC;
  v_daily_rate NUMERIC;
  v_balance_before NUMERIC(10,3);
  v_balance_after NUMERIC(10,3);
  v_year INT := EXTRACT(YEAR FROM CURRENT_DATE);
BEGIN
  -- Получаем актуальные данные баланса
  SELECT total_days, COALESCE(carried_over_days, 0), (COALESCE(admin_days, 0) - COALESCE(admin_days_used, 0))
  INTO v_current_total, v_carried_over, v_admin_days
  FROM public.balances 
  WHERE user_id = p_user_id AND year = v_year;
  
  IF NOT FOUND THEN RETURN; END IF;

  -- Получаем ставку начисления
  SELECT (COALESCE(value->>0, value::text))::numeric INTO v_accrual_rate 
  FROM public.system_settings WHERE key = 'accrual_rate_year';
  IF v_accrual_rate IS NULL THEN v_accrual_rate := 28.0; END IF;
  v_daily_rate := v_accrual_rate / 365.0;

  -- Проходим по всем Ожидающим/Одобренным/Утвержденным заявкам этого года
  -- Упорядочиваем строго по дате начала
  FOR v_req IN 
    SELECT lr.id, lr.start_date, lr.end_date, lr.working_days, vt.affects_balance
    FROM public.leave_requests lr
    JOIN public.vacation_types vt ON lr.vacation_type_id = vt.id
    WHERE lr.user_id = p_user_id 
      AND EXTRACT(YEAR FROM lr.start_date) = v_year
      AND lr.status IN ('pending', 'approved', 'confirmed')
    ORDER BY lr.start_date ASC, lr.created_at ASC
  LOOP
    -- Считаем прогноз Before: (Начислено на сегодня + Перенос + Админ дни) + (Начисления до старта) - (Дни уже обработанных в этом цикле заявок)
    -- Мы НЕ вычитаем v_current_used из базы, так как v_running_used соберет все заявки, включая уже утвержденные
    v_balance_before := (v_current_total + v_carried_over + v_admin_days) 
                        + ((v_req.start_date - CURRENT_DATE)::numeric * v_daily_rate) 
                        - v_running_used;
    
    -- Прогноз AFTER: Before + начисления за время отпуска - рабочие дни (если влияют)
    v_balance_after := v_balance_before + ((v_req.end_date - v_req.start_date)::numeric * v_daily_rate);
    
    IF v_req.affects_balance THEN
       v_balance_after := v_balance_after - v_req.working_days;
       -- Накапливаем использованные дни для следующих заявок в очереди
       v_running_used := v_running_used + v_req.working_days;
    END IF;

    -- Сохраняем снапшот без вызова триггеров (обновление только полей прогноза)
    UPDATE public.leave_requests 
    SET balance_before = v_balance_before, 
        balance_after = v_balance_after 
    WHERE id = v_req.id;
  END LOOP;
END;
$$;

-- Автоматическое обновление баланса (used/pending) при изменении заявок
CREATE OR REPLACE FUNCTION public.update_balance_on_request_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET "search_path" TO 'public'
AS $$
DECLARE
  v_year INT;
  v_user_id UUID;
  v_balance_id UUID;
  v_used NUMERIC(10,3);
  v_pending NUMERIC(10,3);
BEGIN
  -- Защита от рекурсии: не срабатываем при обновлении снапшотов баланса
  IF (TG_OP = 'UPDATE') THEN
    IF (OLD.status IS NOT DISTINCT FROM NEW.status AND
        OLD.start_date IS NOT DISTINCT FROM NEW.start_date AND
        OLD.end_date IS NOT DISTINCT FROM NEW.end_date AND
        OLD.working_days IS NOT DISTINCT FROM NEW.working_days AND
        OLD.vacation_type_id IS NOT DISTINCT FROM NEW.vacation_type_id AND
        OLD.user_id IS NOT DISTINCT FROM NEW.user_id AND
        OLD.comment IS NOT DISTINCT FROM NEW.comment) THEN
      RETURN NEW;
    END IF;
  END IF;

  IF (TG_OP = 'DELETE') THEN
    v_user_id := OLD.user_id; v_year := EXTRACT(YEAR FROM OLD.start_date);
  ELSE
    v_user_id := NEW.user_id; v_year := EXTRACT(YEAR FROM NEW.start_date);
  END IF;

  INSERT INTO public.balances (user_id, year) VALUES (v_user_id, v_year) ON CONFLICT (user_id, year) DO NOTHING;
  SELECT id INTO v_balance_id FROM public.balances WHERE user_id = v_user_id AND year = v_year;

  -- Считаем использованные дни только для типов отпуска, влияющих на баланс
  SELECT COALESCE(SUM(lr.working_days), 0) INTO v_used 
  FROM public.leave_requests lr
  JOIN public.vacation_types vt ON lr.vacation_type_id = vt.id
  WHERE lr.user_id = v_user_id 
    AND EXTRACT(YEAR FROM lr.start_date) = v_year 
    AND lr.status = 'confirmed'
    AND vt.affects_balance = true;
  
  -- Считаем ожидающие дни только для типов отпуска, влияющих на баланс
  SELECT COALESCE(SUM(lr.working_days), 0) INTO v_pending 
  FROM public.leave_requests lr
  JOIN public.vacation_types vt ON lr.vacation_type_id = vt.id
  WHERE lr.user_id = v_user_id 
    AND EXTRACT(YEAR FROM lr.start_date) = v_year 
    AND lr.status IN ('pending', 'approved')
    AND vt.affects_balance = true;

  UPDATE public.balances SET used_days = v_used, pending_days = v_pending, updated_at = NOW() WHERE id = v_balance_id;
  
  -- ПЕРЕСЧИТЫВАЕМ СНАПШОТЫ ДЛЯ ВСЕХ ЗАЯВОК ПОЛЬЗОВАТЕЛЯ
  PERFORM public.update_request_snapshots(v_user_id);
  
  RETURN NULL;
END;
$$;

-- Аудит профилей
CREATE OR REPLACE FUNCTION public.log_profile_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
    IF (TG_OP = 'UPDATE') THEN
        INSERT INTO public.audit_logs (table_name, record_id, operation, old_values, new_values, changed_by)
        VALUES ('profiles', NEW.id, 'UPDATE', to_jsonb(OLD), to_jsonb(NEW), auth.uid());
        RETURN NEW;
    END IF;
    RETURN NULL;
END;
$$;

-- Инициализация баланса для нового пользователя
CREATE OR REPLACE FUNCTION public.init_user_balance()
RETURNS trigger 
SET "search_path" TO 'public'
AS $$
BEGIN
  PERFORM public.initialize_balance_for_user(NEW.id, EXTRACT(YEAR FROM CURRENT_DATE)::INT);
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 7. ТРИГГЕРЫ
CREATE OR REPLACE TRIGGER "balances_updated_at" BEFORE UPDATE ON "public"."balances" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at"();
CREATE OR REPLACE TRIGGER "leave_request_history_trigger" AFTER UPDATE ON "public"."leave_requests" FOR EACH ROW EXECUTE FUNCTION "public"."log_leave_request_changes"();
CREATE OR REPLACE TRIGGER "leave_requests_updated_at" BEFORE UPDATE ON "public"."leave_requests" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at"();
CREATE OR REPLACE TRIGGER "notification_on_status_change" AFTER UPDATE ON "public"."leave_requests" FOR EACH ROW EXECUTE FUNCTION "public"."create_notification_on_status_change"();
CREATE OR REPLACE TRIGGER "on_new_request_notification" AFTER INSERT ON "public"."leave_requests" FOR EACH ROW EXECUTE FUNCTION "public"."create_notification_on_new_request"();
CREATE OR REPLACE TRIGGER "profiles_updated_at" BEFORE UPDATE ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at"();
CREATE OR REPLACE TRIGGER "units_updated_at" BEFORE UPDATE ON "public"."units" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at"();
CREATE OR REPLACE TRIGGER "positions_updated_at" BEFORE UPDATE ON "public"."positions" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at"();

-- Функциональные триггеры
DROP TRIGGER IF EXISTS trg_update_balance_on_request_change ON public.leave_requests;
CREATE TRIGGER trg_update_balance_on_request_change 
AFTER INSERT OR UPDATE OR DELETE ON public.leave_requests 
FOR EACH ROW EXECUTE FUNCTION public.update_balance_on_request_change();

DROP TRIGGER IF EXISTS trg_audit_profiles ON public.profiles;
CREATE TRIGGER trg_audit_profiles 
AFTER UPDATE ON public.profiles 
FOR EACH ROW EXECUTE FUNCTION public.log_profile_changes();

-- Триггеры автоматизации (связаны с auth)
CREATE OR REPLACE TRIGGER "on_auth_user_created" AFTER INSERT ON "auth"."users" FOR EACH ROW EXECUTE FUNCTION "public"."handle_new_user"();
CREATE OR REPLACE TRIGGER "on_profile_created" AFTER INSERT ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."init_user_balance"();

-- 8. ОГРАНИЧЕНИЯ И СВЯЗИ (ADD CONSTRAINT)
ALTER TABLE ONLY "public"."balances" ADD CONSTRAINT "balances_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."balances" ADD CONSTRAINT "balances_user_id_year_key" UNIQUE ("user_id", "year");
ALTER TABLE ONLY "public"."blocked_dates" ADD CONSTRAINT "blocked_dates_date_key" UNIQUE ("date");
ALTER TABLE ONLY "public"."blocked_dates" ADD CONSTRAINT "blocked_dates_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."comment_templates" ADD CONSTRAINT "comment_templates_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."leave_request_history" ADD CONSTRAINT "leave_request_history_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."leave_requests" ADD CONSTRAINT "leave_requests_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."notifications" ADD CONSTRAINT "notifications_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."profiles" ADD CONSTRAINT "profiles_email_key" UNIQUE ("email");
ALTER TABLE ONLY "public"."profiles" ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."units" ADD CONSTRAINT "units_name_key" UNIQUE ("name");
ALTER TABLE ONLY "public"."units" ADD CONSTRAINT "units_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."user_roles" ADD CONSTRAINT "user_roles_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."user_roles" ADD CONSTRAINT "user_roles_user_id_role_key" UNIQUE ("user_id", "role");
ALTER TABLE ONLY "public"."vacation_types" ADD CONSTRAINT "vacation_types_name_key" UNIQUE ("name");
ALTER TABLE ONLY "public"."vacation_types" ADD CONSTRAINT "vacation_types_pkey" PRIMARY KEY ("id");
ALTER TABLE ONLY "public"."positions" ADD CONSTRAINT "positions_name_key" UNIQUE ("name");
ALTER TABLE ONLY "public"."positions" ADD CONSTRAINT "positions_pkey" PRIMARY KEY ("id");

ALTER TABLE ONLY "public"."balances" ADD CONSTRAINT "balances_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."blocked_dates" ADD CONSTRAINT "blocked_dates_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."units" ADD CONSTRAINT "fk_units_manager" FOREIGN KEY ("manager_id") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."leave_request_history" ADD CONSTRAINT "leave_request_history_changed_by_fkey" FOREIGN KEY ("changed_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."leave_request_history" ADD CONSTRAINT "leave_request_history_request_id_fkey" FOREIGN KEY ("request_id") REFERENCES "public"."leave_requests"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."leave_requests" ADD CONSTRAINT "leave_requests_approved_by_fkey" FOREIGN KEY ("approved_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."leave_requests" ADD CONSTRAINT "leave_requests_confirmed_by_fkey" FOREIGN KEY ("confirmed_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."leave_requests" ADD CONSTRAINT "leave_requests_rejected_by_fkey" FOREIGN KEY ("rejected_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."leave_requests" ADD CONSTRAINT "leave_requests_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."leave_requests" ADD CONSTRAINT "leave_requests_vacation_type_id_fkey" FOREIGN KEY ("vacation_type_id") REFERENCES "public"."vacation_types"("id");
ALTER TABLE ONLY "public"."notifications" ADD CONSTRAINT "notifications_related_request_id_fkey" FOREIGN KEY ("related_request_id") REFERENCES "public"."leave_requests"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."notifications" ADD CONSTRAINT "notifications_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."profiles" ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;
ALTER TABLE ONLY "public"."profiles" ADD CONSTRAINT "profiles_manager_id_fkey" FOREIGN KEY ("manager_id") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."profiles" ADD CONSTRAINT "profiles_unit_id_fkey" FOREIGN KEY ("unit_id") REFERENCES "public"."units"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."profiles" ADD CONSTRAINT "profiles_position_id_fkey" FOREIGN KEY ("position_id") REFERENCES "public"."positions"("id") ON DELETE SET NULL;
ALTER TABLE ONLY "public"."user_roles" ADD CONSTRAINT "user_roles_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;

-- 9. ПОЛИТИКИ (RLS)
ALTER TABLE "public"."balances" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."blocked_dates" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."comment_templates" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."leave_request_history" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."leave_requests" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."notifications" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."units" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."user_roles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."vacation_types" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."positions" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."system_settings" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."audit_logs" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "public"."invitations" ENABLE ROW LEVEL SECURITY;

-- balances policies
CREATE POLICY "Admins can manage balances" ON "public"."balances" TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role")) WITH CHECK ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role"));
CREATE POLICY "Managers and Admins can view all balances" ON "public"."balances" FOR SELECT TO "authenticated" USING (("public"."has_role"("auth"."uid"(), 'admin'::"text") OR "public"."has_role"("auth"."uid"(), 'manager'::"text") OR ("user_id" = "auth"."uid"())));

-- blocked_dates policies
CREATE POLICY "Admins can manage blocked dates" ON "public"."blocked_dates" TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role")) WITH CHECK ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role"));
CREATE POLICY "Anyone can view blocked dates" ON "public"."blocked_dates" FOR SELECT TO "authenticated" USING (true);

-- leave_requests policies
CREATE POLICY "Anyone can view leave requests" ON "public"."leave_requests" FOR SELECT TO "authenticated" USING (public.is_active_employee());
CREATE POLICY "Admins full access to requests" ON "public"."leave_requests" TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role")) WITH CHECK ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role"));
CREATE POLICY "Users can create own requests" ON "public"."leave_requests" FOR INSERT TO "authenticated" WITH CHECK (("user_id" = "auth"."uid"()) AND public.is_active_employee());
CREATE POLICY "Users can update own pending requests" ON "public"."leave_requests" FOR UPDATE TO "authenticated" USING ((("user_id" = "auth"."uid"()) AND ("status" = 'pending'::"text")) AND public.is_active_employee()) WITH CHECK (("user_id" = "auth"."uid"()));
CREATE POLICY "Users can delete own pending requests" ON "public"."leave_requests" FOR DELETE TO "authenticated" USING ((("user_id" = "auth"."uid"()) AND ("status" = 'pending'::"text")) AND public.is_active_employee());
CREATE POLICY "Managers can update subordinates requests" ON "public"."leave_requests" FOR UPDATE TO "authenticated" USING (EXISTS (SELECT 1 FROM public.profiles WHERE id = leave_requests.user_id AND manager_id = auth.uid())) WITH CHECK (EXISTS (SELECT 1 FROM public.profiles WHERE id = leave_requests.user_id AND manager_id = auth.uid()));

-- profiles policies
CREATE POLICY "admins_read_all_profiles" ON "public"."profiles" FOR SELECT TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"text"));
CREATE POLICY "authenticated_read_basic_profiles" ON "public"."profiles" FOR SELECT TO "authenticated" 
USING ((public.is_active_employee() AND status != 'terminated') OR public.has_role(auth.uid(), 'admin'));
CREATE POLICY "managers_read_subordinates" ON "public"."profiles" FOR SELECT TO "authenticated" USING (("manager_id" = "auth"."uid"()) AND public.is_active_employee());
CREATE POLICY "users_read_own_profile" ON "public"."profiles" FOR SELECT TO "authenticated" USING (("id" = "auth"."uid"()));
CREATE POLICY "users_update_own_profile" ON "public"."profiles" FOR UPDATE TO "authenticated" USING (("id" = "auth"."uid"()) AND public.is_active_employee());
CREATE POLICY "Admins can update profiles" ON "public"."profiles" FOR UPDATE TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"text")) WITH CHECK ("public"."has_role"("auth"."uid"(), 'admin'::"text"));
CREATE POLICY "Admins can delete profiles" ON "public"."profiles" FOR DELETE TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"text"));
CREATE POLICY "Postgres can insert profiles" ON "public"."profiles" FOR INSERT TO "postgres" WITH CHECK (true);
CREATE POLICY "Service role can insert profiles" ON "public"."profiles" FOR INSERT TO "service_role" WITH CHECK (true);

-- system_settings policies
CREATE POLICY "Anon can view signup setting" ON "public"."system_settings" FOR SELECT TO "anon" USING (key = 'allow_public_signup');
CREATE POLICY "Admins can view system settings" ON "public"."system_settings" FOR SELECT TO "authenticated" USING (public.is_active_employee());
CREATE POLICY "Admins can manage system settings" ON "public"."system_settings" TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin')) WITH CHECK ("public"."has_role"("auth"."uid"(), 'admin'));

-- audit_logs policies
CREATE POLICY "Admins can view audit logs" ON "public"."audit_logs" FOR SELECT TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role"));
CREATE POLICY "Users can view their own audit logs" ON "public"."audit_logs" FOR SELECT TO "authenticated" USING (record_id = auth.uid());

-- Other policies
CREATE POLICY "Anyone can view vacation types" ON "public"."vacation_types" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "Admins can manage vacation types" ON "public"."vacation_types" TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role")) WITH CHECK ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role"));
CREATE POLICY "Anyone can view positions" ON "public"."positions" FOR SELECT TO "authenticated" USING (true);
CREATE POLICY "Admins can manage positions" ON "public"."positions" TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role")) WITH CHECK ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role"));
CREATE POLICY "Authenticated users can view units" ON "public"."units" FOR SELECT TO "authenticated" USING (public.is_active_employee());
CREATE POLICY "Admins can manage units" ON "public"."units" TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role")) WITH CHECK ("public"."has_role"("auth"."uid"(), 'admin'::"public"."app_role"));
CREATE POLICY "admins_manage_roles" ON "public"."user_roles" TO "authenticated" USING ("public"."has_role"("auth"."uid"(), 'admin'::"text"));
CREATE POLICY "allow_read_own_role" ON "public"."user_roles" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));
CREATE POLICY "allow_service_role_all" ON "public"."user_roles" TO "service_role" USING (true) WITH CHECK (true);
CREATE POLICY "Users can view own notifications" ON "public"."notifications" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));
CREATE POLICY "Users can update own notifications" ON "public"."notifications" FOR UPDATE TO "authenticated" USING (("user_id" = "auth"."uid"())) WITH CHECK (("user_id" = "auth"."uid"()));

-- invitations policies
CREATE POLICY "Admins can manage invitations" ON "public"."invitations" TO "authenticated" USING (public.has_role(auth.uid(), 'admin'));

-- Realtime
ALTER PUBLICATION "supabase_realtime" ADD TABLE ONLY "public"."notifications";

-- 10. ПРАВА (GRANT)
GRANT ALL ON SCHEMA "public" TO "authenticated", "service_role";
GRANT ALL ON ALL TABLES IN SCHEMA "public" TO "authenticated", "service_role";
GRANT ALL ON ALL SEQUENCES IN SCHEMA "public" TO "authenticated", "service_role";
GRANT ALL ON ALL FUNCTIONS IN SCHEMA "public" TO "authenticated", "service_role";
GRANT ALL ON TABLE "public"."invitations" TO "authenticated", "service_role";
GRANT SELECT ON TABLE "public"."vacation_types" TO "anon";
GRANT SELECT ON TABLE "public"."system_settings" TO "anon";

-- 11. НАЧАЛЬНЫЕ ДАННЫЕ (SEED DATA)
INSERT INTO public.system_settings (key, value) VALUES
    ('company_name', '"Фланг отпуска"'),
    ('allow_negative_balance', 'false'),
    ('accrual_rate', '"2.33"'),
    ('accrual_rate_year', '28'),
    ('calculation_method', '"calendar"'),
    ('standard_working_days', '[1, 2, 3, 4, 5]'),
    ('carry_over_unused_days', 'true'),
    ('allow_public_signup', 'true')
ON CONFLICT (key) DO NOTHING;

INSERT INTO "public"."vacation_types" ("name", "color", "affects_balance", "requires_approval", "is_active")
VALUES
    ('Основной ежегодный отпуск', '#22C55E', true, true, true),
    ('Больничный', '#EF4444', false, false, true),
    ('Отпуск за свой счет', '#64748B', false, true, true)
ON CONFLICT ("name") DO NOTHING;

-- 12. КРОН-ЗАДАЧИ
SELECT cron.schedule(
  'daily-vacation-accrual',
  '0 0 * * *',
  'SELECT public.accrue_vacation_days()'
);

-- Финальный сброс кеша
NOTIFY pgrst, 'reload schema';
