--
-- PostgreSQL database dump
--

-- Dumped from database version 17.0
-- Dumped by pg_dump version 17.0

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: calculate_total_sale_amount(numeric, numeric, numeric); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.calculate_total_sale_amount(sale_price numeric, discount numeric, tax numeric) RETURNS numeric
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN (sale_price - discount + tax);
END;
$$;


ALTER FUNCTION public.calculate_total_sale_amount(sale_price numeric, discount numeric, tax numeric) OWNER TO postgres;

--
-- Name: get_available_cars_count(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.get_available_cars_count() RETURNS integer
    LANGUAGE plpgsql
    AS $$
DECLARE
    available_count INTEGER;
BEGIN
    SELECT COUNT(*)
    INTO available_count
    FROM Car
    WHERE availability_status = 'available';  -- lowercase only

    RETURN available_count;
END;
$$;


ALTER FUNCTION public.get_available_cars_count() OWNER TO postgres;

--
-- Name: log_test_drive(character varying, integer, integer, date, integer, text); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.log_test_drive(IN p_reg_no character varying, IN p_customer_id integer, IN p_employee_id integer, IN p_drive_date date DEFAULT CURRENT_DATE, IN p_duration_minutes integer DEFAULT 30, IN p_notes text DEFAULT NULL::text)
    LANGUAGE plpgsql
    AS $_$
BEGIN
    -- Start transaction (all steps must succeed or fail together)
    BEGIN
        -- 1. Check if car exists and is available
        IF NOT EXISTS (SELECT 1 FROM Car WHERE reg_no = p_reg_no) THEN
            RAISE EXCEPTION 'Car % does not exist', p_reg_no;
        ELSIF (SELECT availability_status FROM Car WHERE reg_no = p_reg_no) != 'Available' THEN
            RAISE EXCEPTION 'Car % is not available for test drives', p_reg_no;
        END IF;
        
        -- 2. Check if customer exists
        IF NOT EXISTS (SELECT 1 FROM Customer WHERE customer_id = p_customer_id) THEN
            RAISE EXCEPTION 'Customer ID % does not exist', p_customer_id;
        END IF;
        
        -- 3. Check if employee exists
        IF NOT EXISTS (SELECT 1 FROM Employee WHERE employee_id = p_employee_id) THEN
            RAISE EXCEPTION 'Employee ID % does not exist', p_employee_id;
        END IF;
        
        -- 4. Log test drive in Invoice table (with $0 amount)
        INSERT INTO Invoice (
            sale_id,           -- NULL (not a sale)
            issue_date,
            due_date,
            status,
            notes
        ) VALUES (
            NULL,
            p_drive_date,
            p_drive_date,      -- Due immediately
            'Completed',
            'TEST DRIVE | ' || 
            'Customer: ' || (SELECT name FROM Customer WHERE customer_id = p_customer_id) || ' | ' ||
            'Duration: ' || p_duration_minutes || ' mins | ' ||
            COALESCE(p_notes, 'No additional notes')
        );
        
        -- 5. (Optional) Track in Payment table for auditing
        INSERT INTO Payment (
            sale_id,          -- NULL (not a sale)
            payment_type,
            amount,
            payment_date
        ) VALUES (
            NULL,
            'Test Drive',
            0.00,             -- $0 charge
            p_drive_date
        );
        
        -- If everything worked, save changes
        COMMIT;
        
        RAISE NOTICE 'Test drive logged successfully for car %', p_reg_no;
    EXCEPTION
        WHEN OTHERS THEN
            -- If any error occurred, undo everything
            ROLLBACK;
            RAISE EXCEPTION 'Test drive logging failed: %', SQLERRM;
    END;
END;
$_$;


ALTER PROCEDURE public.log_test_drive(IN p_reg_no character varying, IN p_customer_id integer, IN p_employee_id integer, IN p_drive_date date, IN p_duration_minutes integer, IN p_notes text) OWNER TO postgres;

--
-- Name: mark_car_as_sold(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.mark_car_as_sold() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    UPDATE Car
    SET availability_status = 'sold'
    WHERE reg_no = NEW.reg_no;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.mark_car_as_sold() OWNER TO postgres;

--
-- Name: prevent_sale_if_unavailable(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.prevent_sale_if_unavailable() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    
    IF (SELECT availability_status FROM Car WHERE reg_no = NEW.reg_no) != 'Available' THEN
        RAISE EXCEPTION 'Car % is not available for sale (Current status: %)', 
                        NEW.reg_no, 
                        (SELECT availability_status FROM Car WHERE reg_no = NEW.reg_no);
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.prevent_sale_if_unavailable() OWNER TO postgres;

--
-- Name: process_car_sale(character varying, integer, integer, numeric, numeric, numeric); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.process_car_sale(IN p_reg_no character varying, IN p_customer_id integer, IN p_employee_id integer, IN p_sale_price numeric, IN p_discount numeric DEFAULT 0, IN p_tax_rate numeric DEFAULT 0)
    LANGUAGE plpgsql
    AS $$ 
DECLARE 
    v_tax_amount NUMERIC(10,2); 
    v_total_amount NUMERIC(10,2); 
    v_car_status VARCHAR(20); 
    v_sale_id INTEGER; 
BEGIN 
    -- Start of simulated transaction block
    BEGIN

        -- Step 1: Check car availability
        SELECT availability_status INTO v_car_status 
        FROM Car  
        WHERE reg_no = p_reg_no; 
 
        IF v_car_status IS NULL THEN 
            RAISE EXCEPTION 'Car with registration % does not exist', p_reg_no; 
        ELSIF v_car_status != 'Available' THEN 
            RAISE EXCEPTION 'Car % is not available for sale (Current status: %)',  
                            p_reg_no, v_car_status; 
        END IF; 
 
        -- Step 2: Calculate totals
        v_tax_amount := (p_sale_price - p_discount) * p_tax_rate / 100; 
        v_total_amount := p_sale_price - p_discount + v_tax_amount; 
 
        -- Step 3: Insert into Sale
        INSERT INTO Sale ( 
            reg_no, customer_id, employee_id, sale_date, 
            sale_price, discount_applied, tax_amount, total_amount 
        ) 
        VALUES ( 
            p_reg_no, p_customer_id, p_employee_id, CURRENT_DATE, 
            p_sale_price, p_discount, v_tax_amount, v_total_amount 
        ) 
        RETURNING sale_id INTO v_sale_id; 
 
        -- Step 4: Update car status
        UPDATE Car  
        SET availability_status = 'Sold' 
        WHERE reg_no = p_reg_no; 
 
        -- Step 5: Record Payment
        INSERT INTO Payment ( 
            sale_id, payment_type, amount, payment_date 
        ) 
        VALUES ( 
            v_sale_id, 'Cash', v_total_amount, CURRENT_DATE 
        ); 
 
        -- Step 6: Generate Invoice
        INSERT INTO Invoice ( 
            sale_id, issue_date, due_date, status 
        ) 
        VALUES ( 
            v_sale_id, CURRENT_DATE, CURRENT_DATE + INTERVAL '30 days', 'Paid' 
        ); 

        RAISE NOTICE 'COMMIT: Sale completed successfully. Sale ID: %, Total Amount: %',  
                     v_sale_id, v_total_amount;
	
    EXCEPTION
        WHEN OTHERS THEN
            
            RAISE NOTICE ' ROLLBACK: Error occurred - %', SQLERRM;
            -- Rethrow the exception so PostgreSQL rolls back automatically
            RAISE;
		
    END;
END; 
$$;


ALTER PROCEDURE public.process_car_sale(IN p_reg_no character varying, IN p_customer_id integer, IN p_employee_id integer, IN p_sale_price numeric, IN p_discount numeric, IN p_tax_rate numeric) OWNER TO postgres;

--
-- Name: register_and_test_drive(character varying, character varying, character varying, character varying, date, character varying, integer, character varying, integer, date, integer, text); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.register_and_test_drive(IN p_name character varying, IN p_email character varying, IN p_phone character varying, IN p_address character varying, IN p_dob date, IN p_license character varying, IN p_credit_score integer, IN p_reg_no character varying, IN p_employee_id integer, IN p_drive_date date DEFAULT CURRENT_DATE, IN p_duration_minutes integer DEFAULT 30, IN p_notes text DEFAULT NULL::text)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_customer_id INT;
    v_car_status VARCHAR(20);
BEGIN
    BEGIN
        -- Step 1: Check if customer already exists
        SELECT customer_id INTO v_customer_id 
        FROM Customer 
        WHERE email = p_email;

        IF v_customer_id IS NULL THEN
            -- Insert new customer
            INSERT INTO Customer (
                name, email, phone, address, date_of_birth, 
                driver_license_number, credit_score
            )
            VALUES (
                p_name, p_email, p_phone, p_address, p_dob, 
                p_license, p_credit_score
            )
            RETURNING customer_id INTO v_customer_id;
        END IF;

        -- Step 2: Check car availability
        SELECT availability_status INTO v_car_status 
        FROM Car 
        WHERE reg_no = p_reg_no;

        IF v_car_status IS NULL THEN
            RAISE EXCEPTION 'Car with registration % does not exist', p_reg_no;
        ELSIF v_car_status != 'Available' THEN
            RAISE EXCEPTION 'Car % is not available for test drive (Current status: %)', 
                            p_reg_no, v_car_status;
        END IF;

        -- Step 3: Log test drive in Invoice table
        INSERT INTO Invoice (
            sale_id, issue_date, due_date, status, notes
        ) VALUES (
            NULL,
            p_drive_date,
            p_drive_date,
            'Completed',
            'TEST DRIVE | Customer: ' || p_name || ' | Duration: ' || p_duration_minutes || 
            ' mins | ' || COALESCE(p_notes, 'No additional notes')
        );

        -- Step 4: Audit in Payment table (zero charge)
        INSERT INTO Payment (
            sale_id, payment_type, amount, payment_date
        ) VALUES (
            NULL,
            'Test Drive',
            0.00,
            p_drive_date
        );

        
        RAISE NOTICE 'COMMIT: Test drive scheduled for customer % on %', 
                     p_name, p_drive_date;
			
    EXCEPTION
        WHEN OTHERS THEN
            RAISE NOTICE ' ROLLBACK: Error occurred - %', SQLERRM;
            RAISE;
    END;
END;
$$;


ALTER PROCEDURE public.register_and_test_drive(IN p_name character varying, IN p_email character varying, IN p_phone character varying, IN p_address character varying, IN p_dob date, IN p_license character varying, IN p_credit_score integer, IN p_reg_no character varying, IN p_employee_id integer, IN p_drive_date date, IN p_duration_minutes integer, IN p_notes text) OWNER TO postgres;

--
-- Name: set_default_due_date(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.set_default_due_date() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NEW.due_date IS NULL THEN
        NEW.due_date := NEW.issue_date + INTERVAL '15 days';
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.set_default_due_date() OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: User; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public."User" (
    user_id integer NOT NULL,
    employee_id integer,
    username character varying(50),
    password_hash text,
    role character varying(20),
    last_login timestamp without time zone,
    is_active boolean
);


ALTER TABLE public."User" OWNER TO postgres;

--
-- Name: User_user_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public."User_user_id_seq"
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public."User_user_id_seq" OWNER TO postgres;

--
-- Name: User_user_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public."User_user_id_seq" OWNED BY public."User".user_id;


--
-- Name: car; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.car (
    reg_no character varying(20) NOT NULL,
    brand_id integer,
    model_id integer,
    manufacture_year integer,
    color character varying(50),
    mileage integer,
    price numeric(10,2),
    purchase_date date,
    availability_status character varying(20)
);


ALTER TABLE public.car OWNER TO postgres;

--
-- Name: carbrand; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.carbrand (
    brand_id integer NOT NULL,
    brand_name character varying(100),
    country_of_origin character varying(100),
    website character varying(255)
);


ALTER TABLE public.carbrand OWNER TO postgres;

--
-- Name: carbrand_brand_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.carbrand_brand_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.carbrand_brand_id_seq OWNER TO postgres;

--
-- Name: carbrand_brand_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.carbrand_brand_id_seq OWNED BY public.carbrand.brand_id;


--
-- Name: carmodel; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.carmodel (
    model_id integer NOT NULL,
    brand_id integer,
    model_name character varying(100),
    category character varying(50),
    engine_type character varying(50),
    fuel_type character varying(50),
    seating_capacity integer
);


ALTER TABLE public.carmodel OWNER TO postgres;

--
-- Name: carmodel_model_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.carmodel_model_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.carmodel_model_id_seq OWNER TO postgres;

--
-- Name: carmodel_model_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.carmodel_model_id_seq OWNED BY public.carmodel.model_id;


--
-- Name: customer; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.customer (
    customer_id integer NOT NULL,
    name character varying(100),
    email character varying(100),
    phone character varying(15),
    address character varying(100),
    date_of_birth date,
    driver_license_number character varying(50),
    credit_score integer
);


ALTER TABLE public.customer OWNER TO postgres;

--
-- Name: customer_customer_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.customer_customer_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.customer_customer_id_seq OWNER TO postgres;

--
-- Name: customer_customer_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.customer_customer_id_seq OWNED BY public.customer.customer_id;


--
-- Name: dealer; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.dealer (
    dealer_id integer NOT NULL,
    name character varying(100),
    address character varying(100),
    city character varying(50),
    state character varying(50),
    zip_code character varying(10),
    phone character varying(15)
);


ALTER TABLE public.dealer OWNER TO postgres;

--
-- Name: dealer_dealer_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.dealer_dealer_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.dealer_dealer_id_seq OWNER TO postgres;

--
-- Name: dealer_dealer_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.dealer_dealer_id_seq OWNED BY public.dealer.dealer_id;


--
-- Name: employee; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.employee (
    employee_id integer NOT NULL,
    name character varying(100),
    email character varying(100),
    phone character varying(15),
    address character varying(100),
    hire_date date,
    "position" character varying(50),
    salary numeric(10,2),
    dealer_id integer
);


ALTER TABLE public.employee OWNER TO postgres;

--
-- Name: employee_employee_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.employee_employee_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.employee_employee_id_seq OWNER TO postgres;

--
-- Name: employee_employee_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.employee_employee_id_seq OWNED BY public.employee.employee_id;


--
-- Name: invoice; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.invoice (
    invoice_id integer NOT NULL,
    sale_id integer,
    issue_date date,
    due_date date,
    status character varying(20),
    notes text
);


ALTER TABLE public.invoice OWNER TO postgres;

--
-- Name: invoice_invoice_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.invoice_invoice_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.invoice_invoice_id_seq OWNER TO postgres;

--
-- Name: invoice_invoice_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.invoice_invoice_id_seq OWNED BY public.invoice.invoice_id;


--
-- Name: payment; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.payment (
    payment_id integer NOT NULL,
    sale_id integer,
    payment_type character varying(50),
    amount numeric(10,2),
    payment_date date,
    transaction_id character varying(100)
);


ALTER TABLE public.payment OWNER TO postgres;

--
-- Name: payment_payment_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.payment_payment_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.payment_payment_id_seq OWNER TO postgres;

--
-- Name: payment_payment_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.payment_payment_id_seq OWNED BY public.payment.payment_id;


--
-- Name: sale; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.sale (
    sale_id integer NOT NULL,
    reg_no character varying(20),
    customer_id integer,
    employee_id integer,
    sale_date date,
    sale_price numeric(10,2),
    discount_applied numeric(10,2),
    tax_amount numeric(10,2),
    total_amount numeric(10,2)
);


ALTER TABLE public.sale OWNER TO postgres;

--
-- Name: sale_sale_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.sale_sale_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.sale_sale_id_seq OWNER TO postgres;

--
-- Name: sale_sale_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.sale_sale_id_seq OWNED BY public.sale.sale_id;


--
-- Name: User user_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public."User" ALTER COLUMN user_id SET DEFAULT nextval('public."User_user_id_seq"'::regclass);


--
-- Name: carbrand brand_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.carbrand ALTER COLUMN brand_id SET DEFAULT nextval('public.carbrand_brand_id_seq'::regclass);


--
-- Name: carmodel model_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.carmodel ALTER COLUMN model_id SET DEFAULT nextval('public.carmodel_model_id_seq'::regclass);


--
-- Name: customer customer_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.customer ALTER COLUMN customer_id SET DEFAULT nextval('public.customer_customer_id_seq'::regclass);


--
-- Name: dealer dealer_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.dealer ALTER COLUMN dealer_id SET DEFAULT nextval('public.dealer_dealer_id_seq'::regclass);


--
-- Name: employee employee_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.employee ALTER COLUMN employee_id SET DEFAULT nextval('public.employee_employee_id_seq'::regclass);


--
-- Name: invoice invoice_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.invoice ALTER COLUMN invoice_id SET DEFAULT nextval('public.invoice_invoice_id_seq'::regclass);


--
-- Name: payment payment_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payment ALTER COLUMN payment_id SET DEFAULT nextval('public.payment_payment_id_seq'::regclass);


--
-- Name: sale sale_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sale ALTER COLUMN sale_id SET DEFAULT nextval('public.sale_sale_id_seq'::regclass);


--
-- Data for Name: User; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public."User" (user_id, employee_id, username, password_hash, role, last_login, is_active) FROM stdin;
1	1	jsmith	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Admin	2023-06-15 09:23:45	t
2	2	mjohnson	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Manager	2023-06-14 14:12:33	t
3	3	rwilliams	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Sales	2023-06-15 08:45:21	t
4	4	sbrown	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Inventory	2023-06-13 16:30:15	t
5	5	tdavis	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	HR	2023-06-12 11:22:44	t
6	6	jmiller	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Accounting	2023-06-15 10:15:37	t
7	7	bwilson	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Support	2023-06-14 13:05:29	t
8	8	amoore	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Sales	2023-06-11 09:45:18	f
9	9	ttaylor	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Inventory	2023-06-10 15:33:22	t
10	10	sanderson	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Manager	2023-06-15 08:12:55	t
11	11	lthomas	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	HR	2023-06-09 10:45:33	t
12	12	hjackson	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Support	2023-06-08 14:22:11	f
13	13	kwhite	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Sales	2023-06-15 11:05:47	t
14	14	pharris	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Inventory	2023-06-07 09:15:28	t
15	15	jmartin	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Accounting	2023-06-06 16:45:19	t
16	16	dgarcia	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Support	2023-06-05 13:33:42	t
17	17	srodriguez	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Sales	2023-06-04 10:22:35	f
18	18	mlee	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Manager	2023-06-15 07:45:12	t
19	19	dwalker	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	HR	2023-06-03 11:15:48	t
20	20	jhall	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Inventory	2023-06-02 14:45:27	t
21	21	ayoung	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Support	2023-06-01 09:33:19	t
22	22	gallen	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Sales	2023-05-31 16:22:44	t
23	23	rking	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Accounting	2023-05-30 10:45:33	t
24	24	kwright	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Manager	2023-05-29 13:15:22	f
25	25	jscott	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	HR	2023-05-28 08:45:11	t
26	26	ptorres	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Inventory	2023-05-27 15:33:55	t
27	27	enguyen	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Support	2023-05-26 11:22:44	t
28	28	hhill	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Sales	2023-05-25 09:15:33	t
29	29	dflores	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Admin	2023-06-15 10:45:22	t
30	30	jgreen	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Manager	2023-05-24 14:33:11	t
31	31	sadams	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	HR	2023-05-23 10:22:55	f
32	32	rnelson	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Inventory	2023-05-22 16:45:44	t
33	33	cbaker	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Support	2023-05-21 13:33:22	t
34	34	kmitchell	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Sales	2023-05-20 09:22:11	t
35	35	jroberts	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Accounting	2023-05-19 15:15:33	t
36	36	mturner	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Manager	2023-05-18 11:45:22	t
37	37	ephillips	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	HR	2023-05-17 08:33:44	t
38	38	rcampbell	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Inventory	2023-05-16 14:22:55	f
39	39	jparker	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Support	2023-05-15 10:15:33	t
40	40	aevans	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Sales	2023-05-14 16:45:22	t
41	41	medwards	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Admin	2023-06-15 09:33:11	t
42	42	rcollins	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Manager	2023-05-13 13:22:44	t
43	43	astewart	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	HR	2023-05-12 09:15:33	t
44	44	jsanchez	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Inventory	2023-05-11 15:45:22	t
45	45	kmorris	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Support	2023-05-10 11:33:44	f
46	46	rrogers	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Sales	2023-05-09 08:22:55	t
47	47	dreed	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Accounting	2023-05-08 14:15:33	t
48	48	jcook	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Manager	2023-05-07 10:45:22	t
49	49	lmorgan	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	HR	2023-05-06 16:33:11	t
50	50	bbell	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Inventory	2023-05-05 13:22:44	t
51	51	rmurphy	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Support	2023-05-04 09:15:33	t
52	52	jbailey	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Sales	2023-05-03 15:45:22	f
53	53	arivera	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Admin	2023-06-15 08:33:11	t
54	54	hcooper	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Manager	2023-05-02 11:22:44	t
55	55	mrichardson	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	HR	2023-05-01 08:15:33	t
56	56	jcox	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Inventory	2023-04-30 14:45:22	t
57	57	showard	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Support	2023-04-29 10:33:44	t
58	58	jward	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Sales	2023-04-28 16:22:55	t
59	59	atorres	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Accounting	2023-04-27 13:15:33	f
60	60	rpeterson	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Manager	2023-04-26 09:45:22	t
61	61	jgray	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	HR	2023-04-25 15:33:11	t
62	62	aramirez	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Inventory	2023-04-24 11:22:44	t
63	63	djames	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Support	2023-04-23 08:15:33	t
64	64	kwatson	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Sales	2023-04-22 14:45:22	t
65	65	sbrooks	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Admin	2023-06-15 07:33:11	t
66	66	bkelly	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Manager	2023-04-21 10:22:44	t
67	67	nsanders	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	HR	2023-04-20 16:15:33	f
68	68	jprice	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Inventory	2023-04-19 13:45:22	t
69	69	lbennett	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Support	2023-04-18 09:33:44	t
70	70	dwood	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Sales	2023-04-17 15:22:55	t
71	71	cbarnes	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Accounting	2023-04-16 11:15:33	t
72	72	mross	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Manager	2023-04-15 08:45:22	t
73	73	rhenderson	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	HR	2023-04-14 14:33:11	t
74	74	jcoleman	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Inventory	2023-04-13 10:22:44	f
75	75	djenkins	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Support	2023-04-12 16:15:33	t
76	76	aperry	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Sales	2023-04-11 13:45:22	t
77	77	tpowell	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Admin	2023-06-15 06:33:11	t
78	78	clong	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Manager	2023-04-10 09:22:44	t
79	79	jpatterson	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	HR	2023-04-09 15:15:33	t
80	80	hhughes	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Inventory	2023-04-08 11:45:22	t
81	81	rflores	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Support	2023-04-07 08:33:44	t
82	82	awashington	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Sales	2023-04-06 14:22:55	f
83	83	dbutler	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Accounting	2023-04-05 10:15:33	t
84	84	jsimmons	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Manager	2023-04-04 16:45:22	t
85	85	rfoster	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	HR	2023-04-03 13:33:11	t
86	86	kgonzales	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Inventory	2023-04-02 09:22:44	t
87	87	jbryant	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Support	2023-04-01 15:15:33	t
88	88	malexander	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Sales	2023-03-31 11:45:22	t
89	89	drussell	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Admin	2023-06-14 17:33:11	t
90	90	jgriffin	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Manager	2023-03-30 08:22:44	f
91	91	adiaz	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	HR	2023-03-29 14:15:33	t
92	92	jhayes	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Inventory	2023-03-28 10:45:22	t
93	93	lmyers	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	Support	2023-03-27 16:33:44	t
94	94	rford	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Sales	2023-03-26 13:22:55	t
95	95	mhamilton	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Accounting	2023-03-25 09:15:33	t
96	96	jgraham	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Manager	2023-03-24 15:45:22	t
97	97	ssullivan	$2a$10$3xbf43l5sV3W/QO8vZqk.ev5J5hNn7Jz8JbKd9LmNp6r2sV1XyYbG	HR	2023-03-23 11:33:11	f
98	98	cwallace	$2a$10$7yHjKlmnOpQrSxWv9pZs0.Zr8dX5sFgGtHjKp9LmNq2wV3YbCdEfG	Inventory	2023-03-22 08:22:44	t
99	99	jwoods	$2a$10$5tGvFdSrQwEeXzYp9LmNo.PqRsTvWxYz0.KlMnOpQrStUvWxYz01	Support	2023-03-21 14:15:33	t
100	100	mcole	$2a$10$9pZs0.Zr8dX5sFgGtHjKp.LmNq2wV3YbCdEfGhJkLmNoPqRsTvWxY	Sales	2023-03-20 10:45:22	t
\.


--
-- Data for Name: car; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.car (reg_no, brand_id, model_id, manufacture_year, color, mileage, price, purchase_date, availability_status) FROM stdin;
XYZ789	2	8	2019	Black	35000	28000.00	2022-12-01	Sold
DEF456	3	9	2021	White	18000	16500.00	2022-12-10	Sold
GHI789	4	15	2018	Blue	42000	35000.00	2022-11-20	Sold
JKL012	5	18	2020	Black	28000	25000.00	2022-12-05	Sold
MNO345	6	21	2019	Gray	32000	32000.00	2022-12-20	Sold
PQR678	7	25	2020	Red	22000	20000.00	2023-01-02	Sold
STU901	8	29	2018	Silver	45000	42000.00	2023-01-05	Sold
VWX234	9	35	2021	Blue	15000	28000.00	2023-01-10	Sold
YZA567	10	38	2019	Green	38000	18000.00	2023-01-15	Sold
BCD890	11	47	2020	White	32000	38000.00	2023-02-01	Sold
EFG123	12	48	2019	Black	41000	25000.00	2023-02-05	Sold
HIJ456	13	49	2021	Gray	20000	32000.00	2023-02-10	Sold
KLM789	7	26	2020	Blue	28000	17500.00	2023-02-15	Sold
NOP012	6	22	2019	Red	35000	46000.00	2023-02-20	Sold
QRS345	14	53	2021	Silver	12000	21000.00	2023-03-01	Sold
TUV678	15	57	2020	White	25000	35000.00	2023-03-05	Sold
WXY901	16	58	2019	Black	33000	28000.00	2023-03-10	Sold
ZAB234	8	30	2021	Gray	8000	16500.00	2023-03-15	Sold
CDE567	17	59	2020	Blue	22000	40000.00	2023-03-20	Sold
FGH890	18	60	2019	Orange	45000	24000.00	2023-04-01	Sold
IJK123	11	45	2020	Red	18000	33000.00	2023-04-05	Sold
LMN456	12	46	2021	Yellow	12000	20000.00	2023-04-10	Sold
OPQ789	19	61	2018	Purple	38000	44000.00	2023-04-15	Sold
RST012	20	62	2020	White	25000	31000.00	2023-04-20	Sold
UVW345	21	63	2021	Red	8000	22000.00	2023-05-01	Sold
XYZ678	22	64	2019	British Green	28000	35000.00	2023-05-05	Sold
ABC901	23	65	2020	Pearl White	22000	26000.00	2023-05-10	Sold
DEF234	24	66	2021	Graphite	19000	17500.00	2023-05-15	Sold
GHI567	25	67	2019	Crystal Blue	31000	39000.00	2023-05-20	Sold
JKL890	26	68	2020	Santorini Black	27000	29000.00	2023-06-01	Sold
MNO123	27	69	2018	Platinum Silver	42000	20500.00	2023-06-05	Sold
PQR456	28	70	2021	Deep Sea Blue	15000	34000.00	2023-06-10	Sold
STU789	29	71	2019	Quicksilver	38000	44000.00	2023-06-15	Sold
VWX012	30	72	2020	Summit White	29000	24500.00	2023-07-01	Sold
YZA345	1	2	2019	Obsidian Black	33000	36000.00	2023-07-05	Sold
BCD678	2	5	2020	Alpine White	21000	28000.00	2023-07-10	Sold
EFG901	3	10	2021	Glacier White	16000	17500.00	2023-07-15	Sold
HIJ234	4	14	2018	Atomic Silver	46000	41000.00	2023-07-20	Sold
KLM567	5	19	2020	Red Passion	32000	31500.00	2023-08-01	Sold
NOP890	6	23	2019	Modern Steel	36000	22000.00	2023-08-05	Sold
QRS123	7	27	2021	Blueprint	14000	35000.00	2023-08-10	Sold
TUV456	8	31	2020	Gun Metallic	28000	26500.00	2023-08-15	Sold
WXY789	9	36	2018	Soul Red	41000	17500.00	2023-08-20	Sold
ZAB012	10	39	2021	Crystal Black	19000	39500.00	2023-09-01	Sold
CDE345	11	44	2020	Magnetic Gray	31000	29000.00	2023-09-05	Sold
FGH678	12	47	2019	Cherry Red	37000	20500.00	2023-09-10	Sold
IJK901	13	50	2021	Granite Crystal	23000	34000.00	2023-09-15	Sold
LMN234	14	54	2018	Hampton Gray	44000	44000.00	2023-09-20	Sold
OPQ567	15	58	2020	Aurora Black	26000	24500.00	2023-10-01	Sold
RST890	16	59	2019	Reflex Silver	34000	36000.00	2023-10-05	Sold
UVW123	1	3	2021	Iridium Silver	17000	28000.00	2023-10-10	Sold
XYZ456	2	6	2020	Jet Black	29000	17500.00	2023-10-15	Sold
ABC789	3	11	2018	Florett Silver	43000	41000.00	2023-10-20	Sold
DEF012	4	16	2021	Caviar	21000	31500.00	2023-11-01	Sold
GHI345	5	20	2020	Radiant Silver	33000	22000.00	2023-11-05	Sold
JKL678	6	24	2019	Platinum White	35000	35000.00	2023-11-10	Sold
MNO901	7	28	2021	Midnight Black	18000	26500.00	2023-11-15	Sold
PQR234	8	32	2020	Storm Blue	30000	17500.00	2023-11-20	Sold
STU567	9	37	2018	Deep Crystal Blue	40000	39500.00	2023-12-01	Sold
VWX890	10	40	2021	Ice Silver	20000	29000.00	2023-12-05	Sold
YZA123	11	43	2020	Abyss Gray	32000	20500.00	2023-12-10	Sold
BCD456	12	47	2019	Summit White	38000	34000.00	2023-12-15	Sold
EFG789	13	51	2021	Delmonico Red	22000	44000.00	2023-12-20	Sold
HIJ012	14	55	2018	Shimmering Silver	45000	24500.00	2024-01-02	Sold
KLM345	15	59	2020	Clear White	27000	36000.00	2024-01-05	Sold
NOP678	1	4	2019	Designo Diamond White	34000	28000.00	2024-01-10	Sold
QRS901	2	7	2021	Mineral Gray	16000	17500.00	2024-01-15	Sold
TUV234	3	12	2020	Mythos Black	31000	41000.00	2024-01-20	Sold
WXY567	4	17	2018	Eminent White Pearl	41000	31500.00	2024-02-01	Sold
ZAB890	5	21	2021	Stellar Black	19000	22000.00	2024-02-05	Sold
CDE123	6	25	2020	Still Night Pearl	28000	35000.00	2024-02-10	Sold
FGH456	7	29	2019	Wind Chill Pearl	36000	26500.00	2024-02-15	Sold
IJK789	8	33	2021	Super Black	15000	17500.00	2024-02-20	Sold
LMN012	9	38	2018	Machine Gray	43000	39500.00	2024-03-01	Sold
OPQ345	10	41	2020	Magnetite Gray	30000	29000.00	2024-03-05	Sold
RST678	11	44	2019	Oxford White	37000	20500.00	2024-03-10	Sold
UVW901	12	48	2021	Mosaic Black	21000	34000.00	2024-03-15	Sold
XYZ234	13	52	2020	Flame Red	32000	44000.00	2024-03-20	Sold
ABC567	14	56	2018	Calligraphy White	44000	24500.00	2024-04-01	Sold
DEF890	15	60	2019	Snow White Pearl	33000	36000.00	2024-04-05	Sold
GHI123	1	1	2021	Selenite Gray	18000	28000.00	2024-04-10	Sold
JKL456	2	5	2020	Storm Bay	29000	17500.00	2024-04-15	Sold
MNO789	3	9	2018	Navarra Blue	42000	41000.00	2024-04-20	Sold
PQR012	4	15	2021	Nightfall Mica	20000	31500.00	2024-05-01	Sold
STU345	5	18	2020	Dark Adriatic Blue	31000	22000.00	2024-05-05	Sold
VWX678	6	22	2019	Lunar Silver	35000	35000.00	2024-05-10	Sold
YZA901	7	26	2021	Predawn Gray	17000	26500.00	2024-05-15	Sold
BCD234	8	30	2020	Scarlet Ember	28000	17500.00	2024-05-20	Sold
EFG567	9	34	2018	Polymetal Gray	41000	39500.00	2024-06-01	Sold
HIJ890	10	37	2021	Wilderness Green	22000	29000.00	2024-06-05	Sold
KLM123	11	42	2020	Iconic Silver	33000	20500.00	2024-06-10	Sold
NOP456	12	46	2019	Northsky Blue	38000	34000.00	2024-06-15	Sold
QRS789	13	49	2021	Billet Silver	23000	44000.00	2024-06-20	Sold
TUV012	14	53	2018	Quartz White	45000	24500.00	2024-07-01	Sold
WXY345	15	57	2020	Ebony Black	27000	36000.00	2024-07-05	Sold
ZAB678	1	2	2019	Polar White	34000	28000.00	2024-07-10	Sold
FGH234	3	10	2020	Tango Red	31000	41000.00	2024-07-20	Sold
IJK567	4	14	2018	Smoky Granite	41000	31500.00	2024-08-01	Sold
RST456	7	25	2019	Celestial Silver	36000	28500.00	2024-08-15	Available
XYZ012	9	33	2020	Deep Crystal Blue	30000	29500.00	2024-09-01	Available
ABC123	1	1	2020	Silver	25000	22000.00	2022-11-15	sold
CDE901	2	6	2021	Mediterranean Blue	16000	17500.00	2024-07-15	sold
UVW789	8	29	2021	Pearl White	15000	26000.00	2024-08-20	Sold
DEF678	11	40	2021	Lightning Blue	20000	33000.00	2024-09-10	Sold
GHI901	12	44	2020	Red Hot	32000	31000.00	2024-09-15	sold
ABC345	10	36	2018	Jasper Green	43000	23000.00	2024-09-05	sold
LMN890	5	17	2021	Crystal White	19000	35000.00	2024-08-05	sold
OPQ123	6	21	2020	Modern Steel	28000	32000.00	2024-08-10	Sold
\.


--
-- Data for Name: carbrand; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.carbrand (brand_id, brand_name, country_of_origin, website) FROM stdin;
1	Toyota	Japan	www.toyota.com
2	Ford	United States	www.ford.com
3	Volkswagen	Germany	www.vw.com
4	Chevrolet	United States	www.chevrolet.com
5	Honda	Japan	www.honda.com
6	Nissan	Japan	www.nissan.com
7	BMW	Germany	www.bmw.com
8	Mercedes-Benz	Germany	www.mercedes-benz.com
9	Audi	Germany	www.audi.com
10	Hyundai	South Korea	www.hyundai.com
11	Kia	South Korea	www.kia.com
12	Subaru	Japan	www.subaru.com
13	Mazda	Japan	www.mazda.com
14	Lexus	Japan	www.lexus.com
15	Tesla	United States	www.tesla.com
16	Jeep	United States	www.jeep.com
17	Dodge	United States	www.dodge.com
18	Chrysler	United States	www.chrysler.com
19	Ram	United States	www.ramtrucks.com
20	GMC	United States	www.gmc.com
21	Buick	United States	www.buick.com
22	Cadillac	United States	www.cadillac.com
23	Acura	Japan	www.acura.com
24	Infiniti	Japan	www.infiniti.com
25	Volvo	Sweden	www.volvocars.com
26	Land Rover	United Kingdom	www.landrover.com
27	Jaguar	United Kingdom	www.jaguar.com
28	Porsche	Germany	www.porsche.com
29	Mini	United Kingdom	www.mini.com
30	Fiat	Italy	www.fiat.com
31	Alfa Romeo	Italy	www.alfaromeo.com
32	Maserati	Italy	www.maserati.com
33	Ferrari	Italy	www.ferrari.com
34	Lamborghini	Italy	www.lamborghini.com
35	Bentley	United Kingdom	www.bentleymotors.com
36	Rolls-Royce	United Kingdom	www.rolls-roycemotorcars.com
37	Aston Martin	United Kingdom	www.astonmartin.com
38	McLaren	United Kingdom	www.mclaren.com
39	Lotus	United Kingdom	www.lotuscars.com
40	Genesis	South Korea	www.genesis.com
41	Smart	Germany	www.smart.com
42	Maybach	Germany	www.maybach-manufaktur.com
43	Bugatti	France	www.bugatti.com
44	Peugeot	France	www.peugeot.com
45	Renault	France	www.renault.com
46	Citro‰n	France	www.citroen.com
47	DS Automobiles	France	www.dsautomobiles.com
48	Alpine	France	www.alpinecars.com
49	SEAT	Spain	www.seat.com
50	Cupra	Spain	www.cupraofficial.com
51	Skoda	Czech Republic	www.skoda-auto.com
52	Dacia	Romania	www.dacia.com
53	Lada	Russia	www.lada.ru
54	Tata Motors	India	www.tatamotors.com
55	Mahindra	India	www.mahindra.com
56	Maruti Suzuki	India	www.marutisuzuki.com
57	Haval	China	www.haval-global.com
58	Geely	China	www.geely.com
59	BYD	China	www.byd.com
60	Chery	China	www.cheryinternational.com
61	Great Wall Motors	China	www.gwm-global.com
62	MG Motor	United Kingdom	www.mg.co.uk
63	SsangYong	South Korea	www.ssangyong.com
64	Isuzu	Japan	www.isuzu.com
65	Mitsubishi	Japan	www.mitsubishi-motors.com
66	Suzuki	Japan	www.globalsuzuki.com
67	Daihatsu	Japan	www.daihatsu.com
68	Hino	Japan	www.hino-global.com
69	Scion	United States	www.scion.com
70	Saturn	United States	www.saturn.com
71	Pontiac	United States	www.pontiac.com
72	Oldsmobile	United States	www.oldsmobile.com
73	Plymouth	United States	www.plymouth.com
74	HUMMER	United States	www.hummer.com
75	Saab	Sweden	www.saab.com
76	Opel	Germany	www.opel.com
77	Vauxhall	United Kingdom	www.vauxhall.co.uk
78	Holden	Australia	www.holden.com.au
79	Proton	Malaysia	www.proton.com
80	Perodua	Malaysia	www.perodua.com.my
81	Tatra	Czech Republic	www.tatra.cz
82	Wiesmann	Germany	www.wiesmann.com
83	Koenigsegg	Sweden	www.koenigsegg.com
84	Pagani	Italy	www.pagani.com
85	Rimac	Croatia	www.rimac-automobili.com
86	Spyker	Netherlands	www.spykercars.com
87	Noble	United Kingdom	www.noblecars.com
88	Ginetta	United Kingdom	www.ginetta.com
89	BAC	United Kingdom	www.bac-mono.com
90	TVR	United Kingdom	www.tvr.co.uk
91	Morgan	United Kingdom	www.morgan-motor.com
92	Ariel	United Kingdom	www.arielmotor.co.uk
93	Caterham	United Kingdom	www.caterhamcars.com
94	Radical	United Kingdom	www.radicalsportscars.com
95	Zenvo	Denmark	www.zenvoautomotive.com
96	Karma	United States	www.karmaautomotive.com
97	Lucid Motors	United States	www.lucidmotors.com
98	Rivian	United States	www.rivian.com
99	Polestar	Sweden	www.polestar.com
100	Faraday Future	United States	www.ff.com
101	Byton	China	www.byton.com
102	NIO	China	www.nio.com
103	XPeng	China	www.xpeng.com
104	Li Auto	China	www.lixiang.com
105	WM Motor	China	www.wm-motor.com
106	Zotye	China	www.zotye.com
107	JAC Motors	China	www.jacmotors.com
108	ChangAn	China	www.globalchangan.com
109	Brilliance	China	www.brillianceauto.com
110	BAIC	China	www.baicgroup.com
111	Dongfeng	China	www.dfmc.com.cn
112	FAW	China	www.faw.com
113	SAIC Motor	China	www.saicmotor.com
114	Changan	China	www.globalchangan.com
\.


--
-- Data for Name: carmodel; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.carmodel (model_id, brand_id, model_name, category, engine_type, fuel_type, seating_capacity) FROM stdin;
1	1	Camry	Sedan	V6	Gasoline	5
2	1	Corolla	Sedan	I4	Gasoline	5
3	1	RAV4	SUV	I4	Hybrid	5
4	1	Highlander	SUV	V6	Gasoline	7
5	1	Tacoma	Truck	V6	Gasoline	5
6	2	F-150	Truck	V8	Gasoline	3
7	2	Mustang	Sports Car	V8	Gasoline	4
8	2	Explorer	SUV	V6	Gasoline	7
9	2	Escape	SUV	I4	Hybrid	5
10	2	Bronco	SUV	V6	Gasoline	5
11	3	Golf	Hatchback	I4	Gasoline	5
12	3	Jetta	Sedan	I4	Gasoline	5
13	3	Tiguan	SUV	I4	Gasoline	5
14	3	Atlas	SUV	V6	Gasoline	7
15	3	ID.4	SUV	Electric	Electric	5
16	4	Silverado 1500	Truck	V8	Gasoline	3
17	4	Equinox	SUV	I4	Gasoline	5
18	4	Tahoe	SUV	V8	Gasoline	8
19	4	Camaro	Sports Car	V8	Gasoline	4
20	4	Bolt EV	Hatchback	Electric	Electric	5
21	5	Accord	Sedan	I4	Hybrid	5
22	5	Civic	Sedan	I4	Gasoline	5
23	5	CR-V	SUV	I4	Hybrid	5
24	5	Pilot	SUV	V6	Gasoline	8
25	5	Odyssey	Minivan	V6	Gasoline	8
26	6	Altima	Sedan	I4	Gasoline	5
27	6	Rogue	SUV	I4	Gasoline	5
28	6	Frontier	Truck	V6	Gasoline	5
29	6	Leaf	Hatchback	Electric	Electric	5
30	6	Pathfinder	SUV	V6	Gasoline	7
31	7	3 Series	Sedan	I4	Gasoline	5
32	7	5 Series	Sedan	I6	Hybrid	5
33	7	X3	SUV	I4	Gasoline	5
34	7	X5	SUV	V8	Gasoline	5
35	7	i4	Sedan	Electric	Electric	5
36	8	C-Class	Sedan	I4	Gasoline	5
37	8	E-Class	Sedan	V6	Hybrid	5
38	8	GLC	SUV	I4	Gasoline	5
39	8	GLE	SUV	V8	Gasoline	5
40	8	EQS	Sedan	Electric	Electric	5
41	9	A4	Sedan	I4	Gasoline	5
42	9	Q5	SUV	I4	Gasoline	5
43	9	Q7	SUV	V6	Gasoline	7
44	9	e-tron	SUV	Electric	Electric	5
45	9	TT	Coupe	I4	Gasoline	4
46	10	Elantra	Sedan	I4	Gasoline	5
47	10	Tucson	SUV	I4	Hybrid	5
48	10	Santa Fe	SUV	I4	Gasoline	7
49	10	Kona	SUV	Electric	Electric	5
50	10	Palisade	SUV	V6	Gasoline	8
51	11	Sorento	SUV	V6	Gasoline	7
52	11	Telluride	SUV	V6	Gasoline	8
53	11	Sportage	SUV	I4	Hybrid	5
54	11	EV6	SUV	Electric	Electric	5
55	11	Forte	Sedan	I4	Gasoline	5
56	12	Outback	Wagon	H4	Gasoline	5
57	12	Forester	SUV	H4	Gasoline	5
58	12	Crosstrek	SUV	H4	Hybrid	5
59	12	Ascent	SUV	H4	Gasoline	7
60	12	WRX	Sedan	H4	Gasoline	5
61	13	CX-5	SUV	I4	Gasoline	5
62	13	CX-9	SUV	I4	Gasoline	7
63	13	3	Sedan	I4	Gasoline	5
64	13	MX-5 Miata	Convertible	I4	Gasoline	2
65	13	CX-30	SUV	I4	Gasoline	5
66	14	RX	SUV	V6	Hybrid	5
67	14	NX	SUV	I4	Hybrid	5
68	14	ES	Sedan	V6	Hybrid	5
69	14	UX	SUV	I4	Hybrid	5
70	14	LC	Coupe	V8	Gasoline	4
71	15	Model 3	Sedan	Electric	Electric	5
72	15	Model S	Sedan	Electric	Electric	5
73	15	Model X	SUV	Electric	Electric	7
74	15	Model Y	SUV	Electric	Electric	5
75	15	Cybertruck	Truck	Electric	Electric	6
76	16	Wrangler	SUV	V6	Gasoline	5
77	16	Grand Cherokee	SUV	V8	Gasoline	5
78	16	Cherokee	SUV	I4	Gasoline	5
79	16	Compass	SUV	I4	Gasoline	5
80	16	Gladiator	Truck	V6	Gasoline	5
81	17	Charger	Sedan	V8	Gasoline	5
82	17	Challenger	Coupe	V8	Gasoline	5
83	17	Durango	SUV	V8	Gasoline	7
84	17	Hornet	SUV	I4	Hybrid	5
85	17	Grand Caravan	Minivan	V6	Gasoline	7
86	18	300	Sedan	V6	Gasoline	5
87	18	Pacifica	Minivan	V6	Hybrid	7
88	18	Voyager	Minivan	V6	Gasoline	7
89	19	1500	Truck	V8	Gasoline	3
90	19	2500	Truck	V8	Diesel	3
91	19	ProMaster	Van	V6	Gasoline	3
92	20	Sierra 1500	Truck	V8	Gasoline	3
93	20	Yukon	SUV	V8	Gasoline	8
94	20	Acadia	SUV	V6	Gasoline	7
95	20	Hummer EV	Truck	Electric	Electric	5
96	21	Enclave	SUV	V6	Gasoline	7
97	21	Encore	SUV	I4	Gasoline	5
98	21	Envision	SUV	I4	Gasoline	5
99	22	XT5	SUV	V6	Gasoline	5
100	22	Escalade	SUV	V8	Gasoline	8
101	22	CT5	Sedan	V6	Gasoline	5
102	22	Lyriq	SUV	Electric	Electric	5
103	25	XC90	SUV	I4	Hybrid	7
104	25	XC60	SUV	I4	Hybrid	5
105	25	S60	Sedan	I4	Hybrid	5
106	25	C40	SUV	Electric	Electric	5
107	28	911	Sports Car	H6	Gasoline	4
108	28	Cayenne	SUV	V8	Gasoline	5
109	28	Macan	SUV	V6	Gasoline	5
110	28	Taycan	Sedan	Electric	Electric	4
111	33	Roma	Coupe	V8	Gasoline	4
112	33	SF90 Stradale	Sports Car	V8	Hybrid	2
113	33	Portofino	Convertible	V8	Gasoline	2
114	34	Hurac n	Sports Car	V10	Gasoline	2
115	34	Urus	SUV	V8	Gasoline	5
116	34	Aventador	Sports Car	V12	Gasoline	2
117	84	R1T	Truck	Electric	Electric	5
118	84	R1S	SUV	Electric	Electric	7
119	85	Air	Sedan	Electric	Electric	5
120	87	2	Sedan	Electric	Electric	5
121	87	3	SUV	Electric	Electric	5
\.


--
-- Data for Name: customer; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.customer (customer_id, name, email, phone, address, date_of_birth, driver_license_number, credit_score) FROM stdin;
1	James Wilson	james.wilson@email.com	212-555-1001	123 Main St, New York, NY	1985-03-15	DL12345678	725
2	Sarah Johnson	sarah.j@email.com	310-555-2002	456 Oak Ave, Los Angeles, CA	1992-07-22	DL23456789	680
3	Robert Davis	rob.davis@email.com	312-555-3003	789 Pine Rd, Chicago, IL	1978-11-05	DL34567890	710
4	Emily Brown	emily.b@email.com	713-555-4004	101 Elm St, Houston, TX	1989-05-30	DL45678901	690
5	Michael Miller	mike.miller@email.com	602-555-5005	202 Maple Dr, Phoenix, AZ	1983-09-12	DL56789012	745
6	Jennifer Wilson	jenn.w@email.com	215-555-6006	303 Cedar Ln, Philadelphia, PA	1991-02-28	DL67890123	715
7	David Taylor	david.t@email.com	210-555-7007	404 Birch Blvd, San Antonio, TX	1975-12-18	DL78901234	670
8	Jessica Anderson	jess.a@email.com	619-555-8008	505 Spruce Way, San Diego, CA	1988-08-07	DL89012345	730
9	Thomas Martinez	tom.m@email.com	408-555-9009	606 Redwood Ct, San Jose, CA	1980-04-25	DL90123456	695
10	Amanda Thomas	amanda.t@email.com	972-555-1010	707 Willow St, Dallas, TX	1993-01-14	DL01234567	760
11	Christopher Garcia	chris.g@email.com	512-555-1111	808 Magnolia Ave, Austin, TX	1987-06-09	DL12345098	700
12	Elizabeth Rodriguez	liz.r@email.com	904-555-1212	909 Cypress Rd, Jacksonville, FL	1984-10-31	DL23456109	685
13	Daniel Wilson	dan.w@email.com	317-555-1313	1010 Palm Blvd, Indianapolis, IN	1979-07-19	DL34567210	720
14	Michelle Lee	michelle.l@email.com	415-555-1414	1111 Sequoia Dr, San Francisco, CA	1990-03-08	DL45678321	750
15	Charles Hernandez	charlie.h@email.com	614-555-1515	1212 Aspen Way, Columbus, OH	1982-12-24	DL56789432	710
16	Stephanie Gonzalez	steph.g@email.com	704-555-1616	1313 Juniper Ln, Charlotte, NC	1986-05-17	DL67890543	690
17	Joseph Perez	joe.p@email.com	303-555-1717	1414 Sycamore St, Denver, CO	1977-08-03	DL78901654	675
18	Melissa Moore	melissa.m@email.com	206-555-1818	1515 Dogwood Ave, Seattle, WA	1994-11-26	DL89012765	740
19	Andrew Jackson	andy.j@email.com	502-555-1919	1616 Hickory Dr, Louisville, KY	1981-09-14	DL90123876	705
20	Rebecca Martin	becca.m@email.com	602-555-2020	1717 Poplar Way, Phoenix, AZ	1988-02-07	DL01234987	730
21	Matthew White	matt.white@email.com	404-555-2121	1818 Cedar Ct, Atlanta, GA	1983-04-29	DL12346098	715
22	Laura Harris	laura.h@email.com	305-555-2222	1919 Pine St, Miami, FL	1991-07-12	DL23457109	680
23	Kevin Clark	kevin.c@email.com	918-555-2323	2020 Maple Ave, Tulsa, OK	1976-10-05	DL34568210	690
24	Nicole Lewis	nicole.l@email.com	405-555-2424	2121 Oak Dr, Oklahoma City, OK	1989-01-28	DL45679321	725
25	Richard Robinson	rich.r@email.com	503-555-2525	2222 Elm Blvd, Portland, OR	1980-06-21	DL56780432	710
26	Samantha Walker	sam.w@email.com	702-555-2626	2323 Birch Ln, Las Vegas, NV	1992-09-03	DL67891543	740
27	Timothy Young	tim.y@email.com	202-555-2727	2424 Spruce Way, Washington, DC	1985-12-16	DL78902654	695
28	Christina Allen	chris.a@email.com	617-555-2828	2525 Redwood St, Boston, MA	1987-03-09	DL89013765	760
29	Ryan King	ryan.k@email.com	901-555-2929	2626 Willow Ave, Memphis, TN	1978-05-22	DL90124876	705
30	Hannah Wright	hannah.w@email.com	804-555-3030	2727 Magnolia Dr, Richmond, VA	1993-08-15	DL01235987	730
31	Brandon Scott	brandon.s@email.com	505-555-3131	2828 Cypress Blvd, Albuquerque, NM	1984-11-08	DL12347098	685
32	Amber Green	amber.g@email.com	801-555-3232	2929 Palm Ct, Salt Lake City, UT	1981-02-01	DL23458109	720
33	Steven Adams	steve.a@email.com	414-555-3333	3030 Sequoia Ln, Milwaukee, WI	1986-04-24	DL34569210	710
34	Rachel Baker	rachel.b@email.com	402-555-3434	3131 Aspen Way, Omaha, NE	1990-07-17	DL45670321	690
35	Patrick Nelson	pat.n@email.com	803-555-3535	3232 Juniper St, Columbia, SC	1979-10-10	DL56781432	675
36	Megan Hall	megan.h@email.com	615-555-3636	3333 Dogwood Ave, Nashville, TN	1988-01-03	DL67892543	740
37	Joshua Rivera	josh.r@email.com	407-555-3737	3434 Hickory Dr, Orlando, FL	1983-03-26	DL78903654	705
38	Brittany Mitchell	brittany.m@email.com	916-555-3838	3535 Poplar Blvd, Sacramento, CA	1991-06-19	DL89014765	730
39	Justin Carter	justin.c@email.com	317-555-3939	3636 Cedar Way, Indianapolis, IN	1977-09-12	DL90125876	715
40	Victoria Phillips	vicky.p@email.com	502-555-4040	3737 Pine Ct, Louisville, KY	1985-12-05	DL01236987	680
41	Nicholas Evans	nick.e@email.com	405-555-4141	3838 Maple St, Oklahoma City, OK	1980-02-28	DL12348098	690
42	Kayla Turner	kayla.t@email.com	503-555-4242	3939 Oak Ave, Portland, OR	1992-05-21	DL23459109	725
43	Jacob Torres	jacob.t@email.com	702-555-4343	4040 Elm Ln, Las Vegas, NV	1987-08-14	DL34560210	710
44	Allison Parker	allison.p@email.com	202-555-4444	4141 Birch Dr, Washington, DC	1984-11-07	DL45671321	740
45	Tyler Collins	tyler.c@email.com	617-555-4545	4242 Spruce Blvd, Boston, MA	1979-01-30	DL56782432	695
46	Lauren Edwards	lauren.e@email.com	901-555-4646	4343 Redwood Way, Memphis, TN	1986-04-23	DL67893543	760
47	Zachary Stewart	zach.s@email.com	804-555-4747	4444 Willow Ct, Richmond, VA	1993-07-16	DL78904654	705
48	Heather Flores	heather.f@email.com	505-555-4848	4545 Magnolia St, Albuquerque, NM	1981-10-09	DL89015765	730
49	Nathan Morris	nathan.m@email.com	801-555-4949	4646 Cypress Ave, Salt Lake City, UT	1988-01-02	DL90126876	685
50	Rachel Nguyen	rachel.n@email.com	414-555-5050	4747 Palm Dr, Milwaukee, WI	1983-03-25	DL01237987	720
51	Samuel Murphy	sam.m@email.com	402-555-5151	4848 Sequoia Blvd, Omaha, NE	1990-06-18	DL12349098	710
52	Danielle Cook	danielle.c@email.com	803-555-5252	4949 Aspen Ln, Columbia, SC	1978-09-11	DL23450109	690
53	Alexander Rogers	alex.r@email.com	615-555-5353	5050 Juniper Way, Nashville, TN	1985-12-04	DL34561210	675
54	Tiffany Morgan	tiffany.m@email.com	407-555-5454	5151 Dogwood St, Orlando, FL	1980-02-27	DL45672321	740
55	Dylan Bell	dylan.b@email.com	916-555-5555	5252 Hickory Ave, Sacramento, CA	1991-05-20	DL56783432	705
56	Olivia Howard	olivia.h@email.com	317-555-5656	5353 Poplar Dr, Indianapolis, IN	1977-08-13	DL67894543	730
57	Ethan Ward	ethan.w@email.com	502-555-5757	5454 Cedar Ct, Louisville, KY	1984-11-06	DL78905654	715
58	Madison Cox	madison.c@email.com	405-555-5858	5555 Pine Blvd, Oklahoma City, OK	1989-01-29	DL89016765	680
59	Cameron Diaz	cameron.d@email.com	503-555-5959	5656 Maple Way, Portland, OR	1982-04-22	DL90127876	690
60	Alyssa Foster	alyssa.f@email.com	702-555-6060	5757 Oak Ln, Las Vegas, NV	1993-07-15	DL01238987	725
61	Jordan Butler	jordan.b@email.com	202-555-6161	5858 Elm St, Washington, DC	1987-10-08	DL12340098	710
62	Vanessa Simmons	vanessa.s@email.com	617-555-6262	5959 Birch Ave, Boston, MA	1981-01-01	DL23451109	740
63	Austin Foster	austin.f@email.com	901-555-6363	6060 Spruce Dr, Memphis, TN	1986-03-24	DL34562210	695
64	Maria Bennett	maria.b@email.com	804-555-6464	6161 Redwood Blvd, Richmond, VA	1990-06-17	DL45673321	760
65	Cody Reed	cody.r@email.com	505-555-6565	6262 Willow Way, Albuquerque, NM	1979-09-10	DL56784432	705
66	Jasmine Price	jasmine.p@email.com	801-555-6666	6363 Magnolia Ct, Salt Lake City, UT	1984-12-03	DL67895543	730
67	Devin Sanders	devin.s@email.com	414-555-6767	6464 Cypress St, Milwaukee, WI	1991-02-26	DL78906654	685
68	Katherine Brooks	katherine.b@email.com	402-555-6868	6565 Palm Ave, Omaha, NE	1983-05-19	DL89017765	720
69	Connor Wood	connor.w@email.com	803-555-6969	6666 Sequoia Dr, Columbia, SC	1978-08-12	DL90128876	710
70	Haley Barnes	haley.b@email.com	615-555-7070	6767 Aspen Blvd, Nashville, TN	1985-11-05	DL01239987	690
71	Blake Ross	blake.r@email.com	407-555-7171	6868 Juniper Way, Orlando, FL	1980-01-28	DL12341098	675
72	Courtney Henderson	courtney.h@email.com	916-555-7272	6969 Dogwood Ln, Sacramento, CA	1992-04-21	DL23452109	740
73	Trevor Coleman	trevor.c@email.com	317-555-7373	7070 Hickory St, Indianapolis, IN	1987-07-14	DL34563210	705
74	Monica Jenkins	monica.j@email.com	502-555-7474	7171 Poplar Ave, Louisville, KY	1982-10-07	DL45674321	730
75	Derek Perry	derek.p@email.com	405-555-7575	7272 Cedar Dr, Oklahoma City, OK	1989-01-30	DL56785432	715
76	Jacqueline Powell	jackie.p@email.com	503-555-7676	7373 Pine Blvd, Portland, OR	1977-04-23	DL67896543	680
77	Evan Long	evan.l@email.com	702-555-7777	7474 Maple Ct, Las Vegas, NV	1984-07-16	DL78907654	690
78	Brianna Hughes	brianna.h@email.com	202-555-7878	7575 Oak Way, Washington, DC	1991-10-09	DL89018765	725
79	Colton Washington	colton.w@email.com	617-555-7979	7676 Elm St, Boston, MA	1983-01-02	DL90129876	710
80	Veronica Bryant	veronica.b@email.com	901-555-8080	7777 Birch Ave, Memphis, TN	1978-03-25	DL01230987	740
81	Garrett Alexander	garrett.a@email.com	804-555-8181	7878 Spruce Dr, Richmond, VA	1985-06-18	DL12342098	695
82	Erica Russell	erica.r@email.com	505-555-8282	7979 Redwood Blvd, Albuquerque, NM	1990-09-11	DL23453109	760
83	Spencer Griffin	spencer.g@email.com	801-555-8383	8080 Willow Way, Salt Lake City, UT	1981-12-04	DL34564210	705
84	Chelsea Diaz	chelsea.d@email.com	414-555-8484	8181 Magnolia Ct, Milwaukee, WI	1986-02-27	DL45675321	730
85	Tanner Hayes	tanner.h@email.com	402-555-8585	8282 Cypress St, Omaha, NE	1993-05-20	DL56786432	685
86	Kelsey Myers	kelsey.m@email.com	803-555-8686	8383 Palm Ave, Columbia, SC	1980-08-13	DL67897543	720
87	Marcus Ford	marcus.f@email.com	615-555-8787	8484 Sequoia Dr, Nashville, TN	1987-11-06	DL78908654	710
88	Lindsey Hamilton	lindsey.h@email.com	407-555-8888	8585 Aspen Blvd, Orlando, FL	1982-01-29	DL89019765	690
89	Chase Graham	chase.g@email.com	916-555-8989	8686 Juniper Way, Sacramento, CA	1989-04-22	DL90120876	675
90	Alexandra Wallace	alexandra.w@email.com	317-555-9090	8787 Dogwood Ln, Indianapolis, IN	1977-07-15	DL01231987	740
91	Joel West	joel.w@email.com	502-555-9191	8888 Hickory St, Louisville, KY	1984-10-08	DL12343098	705
92	Marissa Cole	marissa.c@email.com	405-555-9292	8989 Poplar Ave, Oklahoma City, OK	1991-01-01	DL23454109	730
93	Bradley Bryant	bradley.b@email.com	503-555-9393	9090 Cedar Dr, Portland, OR	1983-03-24	DL34565210	715
94	Kaitlyn Gordon	kaitlyn.g@email.com	702-555-9494	9191 Pine Blvd, Las Vegas, NV	1978-06-17	DL45676321	680
95	Dennis Shaw	dennis.s@email.com	202-555-9595	9292 Maple Ct, Washington, DC	1985-09-10	DL56787432	690
96	Brenda Snyder	brenda.s@email.com	617-555-9696	9393 Oak Way, Boston, MA	1990-12-03	DL67898543	725
97	Raymond Mason	raymond.m@email.com	901-555-9797	9494 Elm St, Memphis, TN	1981-02-26	DL78909654	710
98	Sabrina Crawford	sabrina.c@email.com	804-555-9898	9595 Birch Ave, Richmond, VA	1986-05-19	DL89010765	740
99	Erik Olson	erik.o@email.com	505-555-9999	9696 Spruce Dr, Albuquerque, NM	1979-08-12	DL90121876	695
100	Angel Webb	angel.w@email.com	801-555-0101	9797 Redwood Blvd, Salt Lake City, UT	1984-11-05	DL01232987	760
101	Carly Simpson	carly.s@email.com	414-555-0202	9898 Willow Way, Milwaukee, WI	1992-01-28	DL12344098	705
102	Lucas Jordan	lucas.j@email.com	402-555-0303	9999 Magnolia Ct, Omaha, NE	1987-04-21	DL23455109	730
104	Gavin Kahanda	gavink@example.com	0711234567	123 Main Street	1990-05-20	DL456156	700
\.


--
-- Data for Name: dealer; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.dealer (dealer_id, name, address, city, state, zip_code, phone) FROM stdin;
1	Premium Auto Group	1500 Main Street	Los Angeles	CA	90210	323-555-0101
2	Golden State Motors	2750 Hollywood Blvd	Hollywood	CA	90028	323-555-0102
3	Bay Area Car Center	3401 Market Street	San Francisco	CA	94102	415-555-0103
4	Silicon Valley Auto	1875 El Camino Real	Palo Alto	CA	94301	650-555-0104
5	Sunset Auto Sales	4200 Sunset Blvd	Los Angeles	CA	90029	323-555-0105
6	Pacific Coast Auto	850 Ocean Avenue	Santa Monica	CA	90401	310-555-0106
7	Orange County Motors	1250 Newport Blvd	Newport Beach	CA	92660	949-555-0107
8	Sacramento Auto Mall	3600 Fulton Avenue	Sacramento	CA	95821	916-555-0108
9	Riverside Auto Center	2100 University Avenue	Riverside	CA	92507	951-555-0109
10	San Diego Car Exchange	4780 Clairemont Drive	San Diego	CA	92117	858-555-0110
11	Lone Star Motors	1800 Congress Avenue	Austin	TX	78701	512-555-0111
12	Houston Auto Plaza	5900 Southwest Freeway	Houston	TX	77057	713-555-0112
13	Dallas Premium Cars	3200 McKinney Avenue	Dallas	TX	75204	214-555-0113
14	San Antonio Auto Mall	1455 Loop 410	San Antonio	TX	78213	210-555-0114
15	Fort Worth Motors	2750 Camp Bowie Blvd	Fort Worth	TX	76107	817-555-0115
16	El Paso Car Center	1200 George Dieter Drive	El Paso	TX	79936	915-555-0116
17	Arlington Auto Group	3450 South Cooper Street	Arlington	TX	76015	817-555-0117
18	Plano Luxury Cars	1875 Preston Road	Plano	TX	75093	972-555-0118
19	Corpus Christi Motors	4200 South Padre Island Drive	Corpus Christi	TX	78411	361-555-0119
20	Lubbock Auto Sales	2600 34th Street	Lubbock	TX	79410	806-555-0120
21	Sunshine Auto Group	1650 Collins Avenue	Miami Beach	FL	33139	305-555-0121
22	Orlando Auto Center	4500 International Drive	Orlando	FL	32819	407-555-0122
23	Tampa Bay Motors	2200 West Kennedy Blvd	Tampa	FL	33606	813-555-0123
24	Jacksonville Auto Mall	8200 Atlantic Blvd	Jacksonville	FL	32211	904-555-0124
25	Fort Lauderdale Cars	1400 Las Olas Blvd	Fort Lauderdale	FL	33301	954-555-0125
26	Naples Luxury Motors	950 Airport Road	Naples	FL	34104	239-555-0126
27	Clearwater Auto Sales	1750 Gulf To Bay Blvd	Clearwater	FL	33755	727-555-0127
28	Tallahassee Motors	2800 Apalachee Parkway	Tallahassee	FL	32301	850-555-0128
29	Gainesville Auto Group	3400 SW Archer Road	Gainesville	FL	32608	352-555-0129
30	St. Petersburg Cars	1950 4th Street North	St. Petersburg	FL	33704	727-555-0130
31	Empire State Motors	1500 Broadway	New York	NY	10036	212-555-0131
32	Buffalo Auto Center	2750 Delaware Avenue	Buffalo	NY	14216	716-555-0132
33	Rochester Car Exchange	1800 Monroe Avenue	Rochester	NY	14618	585-555-0133
34	Syracuse Auto Mall	3200 Erie Blvd East	Syracuse	NY	13214	315-555-0134
35	Albany Motors	1400 Central Avenue	Albany	NY	12205	518-555-0135
36	Long Island Auto	2500 Hempstead Turnpike	Levittown	NY	11756	516-555-0136
37	Westchester Motors	1750 Central Park Avenue	Yonkers	NY	10710	914-555-0137
38	Brooklyn Auto Sales	3600 Flatbush Avenue	Brooklyn	NY	11234	718-555-0138
39	Queens Car Center	4200 Northern Blvd	Long Island City	NY	11101	718-555-0139
40	Staten Island Motors	2800 Richmond Avenue	Staten Island	NY	10314	718-555-0140
41	Windy City Auto	1200 North Michigan Avenue	Chicago	IL	60611	312-555-0141
42	Springfield Motors	2900 South 6th Street	Springfield	IL	62703	217-555-0142
43	Rockford Auto Center	3450 East State Street	Rockford	IL	61108	815-555-0143
44	Peoria Car Exchange	1850 West War Memorial Drive	Peoria	IL	61614	309-555-0144
45	Aurora Auto Mall	2200 North Farnsworth Avenue	Aurora	IL	60505	630-555-0145
46	Joliet Motors	1600 Theodore Street	Joliet	IL	60435	815-555-0146
47	Naperville Auto Group	2750 Ogden Avenue	Naperville	IL	60540	630-555-0147
48	Elgin Car Center	1950 Larkin Avenue	Elgin	IL	60123	847-555-0148
49	Waukegan Motors	3100 Grand Avenue	Waukegan	IL	60085	847-555-0149
50	Decatur Auto Sales	2400 North Water Street	Decatur	IL	62526	217-555-0150
51	Liberty Auto Group	1500 Market Street	Philadelphia	PA	19102	215-555-0151
52	Steel City Motors	2800 Liberty Avenue	Pittsburgh	PA	15222	412-555-0152
53	Allentown Car Center	3200 Lehigh Street	Allentown	PA	18103	610-555-0153
54	Erie Auto Mall	1750 Peach Street	Erie	PA	16501	814-555-0154
55	Reading Motors	2500 Broadcasting Road	Reading	PA	19610	610-555-0155
56	Scranton Auto Sales	1900 North Main Avenue	Scranton	PA	18508	570-555-0156
57	Lancaster Car Exchange	2200 Columbia Avenue	Lancaster	PA	17603	717-555-0157
58	Bethlehem Motors	3400 Easton Avenue	Bethlehem	PA	18017	610-555-0158
59	York Auto Center	1650 Kenneth Road	York	PA	17408	717-555-0159
60	Harrisburg Motors	2900 Derry Street	Harrisburg	PA	17111	717-555-0160
61	Buckeye Auto Group	1400 East Broad Street	Columbus	OH	43205	614-555-0161
62	Cleveland Car Center	2600 Euclid Avenue	Cleveland	OH	44115	216-555-0162
63	Cincinnati Motors	3100 Montgomery Road	Cincinnati	OH	45213	513-555-0163
64	Toledo Auto Mall	1850 Reynolds Road	Toledo	OH	43615	419-555-0164
65	Akron Auto Sales	2200 East Market Street	Akron	OH	44312	330-555-0165
66	Dayton Car Exchange	1750 South Main Street	Dayton	OH	45409	937-555-0166
67	Youngstown Motors	3300 Market Street	Youngstown	OH	44507	330-555-0167
68	Canton Auto Center	2500 Cleveland Avenue	Canton	OH	44709	330-555-0168
69	Mansfield Motors	1900 Park Avenue West	Mansfield	OH	44906	419-555-0169
70	Lima Auto Group	2700 Elida Road	Lima	OH	45805	419-555-0170
71	Motor City Auto	1800 Woodward Avenue	Detroit	MI	48226	313-555-0171
72	Grand Rapids Motors	2900 28th Street SE	Grand Rapids	MI	49512	616-555-0172
73	Ann Arbor Car Center	3200 Washtenaw Avenue	Ann Arbor	MI	48104	734-555-0173
74	Lansing Auto Mall	1650 West Saginaw Highway	Lansing	MI	48917	517-555-0174
75	Flint Motors	2400 Miller Road	Flint	MI	48507	810-555-0175
76	Kalamazoo Auto Sales	1750 West Main Street	Kalamazoo	MI	49006	269-555-0176
77	Dearborn Car Exchange	3100 Michigan Avenue	Dearborn	MI	48124	313-555-0177
78	Sterling Heights Motors	2200 Van Dyke Avenue	Sterling Heights	MI	48310	586-555-0178
79	Warren Auto Center	1900 East 8 Mile Road	Warren	MI	48091	586-555-0179
80	Troy Motors	2600 Big Beaver Road	Troy	MI	48084	248-555-0180
81	Peach State Auto	1500 Peachtree Street	Atlanta	GA	30309	404-555-0181
82	Savannah Motors	2700 Abercorn Street	Savannah	GA	31406	912-555-0182
83	Augusta Car Center	3200 Washington Road	Augusta	GA	30907	706-555-0183
84	Columbus Auto Mall	1850 Victory Drive	Columbus	GA	31903	706-555-0184
85	Macon Motors	2500 Riverside Drive	Macon	GA	31204	478-555-0185
86	Albany Auto Sales	1700 Dawson Road	Albany	GA	31707	229-555-0186
87	Warner Robins Cars	3400 Watson Blvd	Warner Robins	GA	31093	478-555-0187
88	Valdosta Motors	2100 North Ashley Street	Valdosta	GA	31602	229-555-0188
89	Rome Auto Center	1950 Turner McCall Blvd	Rome	GA	30161	706-555-0189
90	Gainesville Motors	2800 Browns Bridge Road	Gainesville	GA	30501	770-555-0190
91	Tar Heel Auto	1600 Glenwood Avenue	Raleigh	NC	27603	919-555-0191
92	Charlotte Motors	2900 South Blvd	Charlotte	NC	28209	704-555-0192
93	Greensboro Car Center	3300 High Point Road	Greensboro	NC	27407	336-555-0193
94	Durham Auto Mall	1750 Chapel Hill Road	Durham	NC	27707	919-555-0194
95	Winston-Salem Motors	2400 Peters Creek Parkway	Winston-Salem	NC	27127	336-555-0195
96	Fayetteville Auto Sales	1850 Skibo Road	Fayetteville	NC	28314	910-555-0196
97	Asheville Car Exchange	3100 Tunnel Road	Asheville	NC	28805	828-555-0197
98	Wilmington Motors	2200 South College Road	Wilmington	NC	28403	910-555-0198
99	Hickory Auto Center	1950 Lenoir Rhyne Blvd	Hickory	NC	28602	828-555-0199
100	Greenville Motors	2700 East 10th Street	Greenville	NC	27858	252-555-0200
\.


--
-- Data for Name: employee; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.employee (employee_id, name, email, phone, address, hire_date, "position", salary, dealer_id) FROM stdin;
1	John Smith	john.smith@autogroup.com	555-100-1001	123 Oak St, New York, NY	2018-03-15	General Manager	85000.00	1
2	Sarah Johnson	sarah.j@autogroup.com	555-100-1002	456 Maple Ave, Brooklyn, NY	2019-05-22	Sales Manager	72000.00	1
3	Michael Brown	michael.b@autogroup.com	555-100-1003	789 Pine Rd, Queens, NY	2020-02-10	Senior Sales Associate	65000.00	1
4	Emily Davis	emily.d@autogroup.com	555-100-1004	101 Elm St, Bronx, NY	2020-07-18	Sales Associate	55000.00	1
5	Robert Wilson	robert.w@autogroup.com	555-100-1005	202 Cedar Ln, Staten Island, NY	2021-01-05	Finance Manager	78000.00	1
6	Jennifer Lee	jennifer.l@autogroup.com	555-100-1006	303 Birch Blvd, Jersey City, NJ	2021-06-30	Service Manager	75000.00	1
7	David Taylor	david.t@autogroup.com	555-100-1007	404 Spruce Way, Hoboken, NJ	2022-03-12	Master Technician	68000.00	1
8	Jessica Martinez	jessica.m@autogroup.com	555-100-1008	505 Redwood Dr, Newark, NJ	2022-09-25	Service Advisor	60000.00	1
9	Christopher Anderson	chris.a@autogroup.com	555-100-1009	606 Willow Ct, Yonkers, NY	2023-01-15	Detailer	45000.00	1
10	Amanda Thomas	amanda.t@autogroup.com	555-100-1010	707 Magnolia Ave, White Plains, NY	2023-04-20	Receptionist	48000.00	1
11	James Rodriguez	james.r@sunsetmotors.com	555-200-2001	123 Sunset Blvd, Los Angeles, CA	2017-06-10	General Manager	88000.00	2
12	Patricia Wilson	patricia.w@sunsetmotors.com	555-200-2002	456 Hollywood Ave, Santa Monica, CA	2018-08-15	Sales Manager	74000.00	2
13	Daniel Garcia	daniel.g@sunsetmotors.com	555-200-2003	789 Vine St, Beverly Hills, CA	2019-04-22	Senior Sales Associate	67000.00	2
14	Linda Martinez	linda.m@sunsetmotors.com	555-200-2004	101 Rodeo Dr, West Hollywood, CA	2020-01-30	Sales Associate	57000.00	2
15	Matthew Robinson	matthew.r@sunsetmotors.com	555-200-2005	202 Wilshire Blvd, Long Beach, CA	2020-09-14	Finance Manager	79000.00	2
16	Elizabeth Clark	elizabeth.c@sunsetmotors.com	555-200-2006	303 Pacific Ave, Anaheim, CA	2021-05-28	Service Manager	76000.00	2
17	Kevin Lewis	kevin.l@sunsetmotors.com	555-200-2007	404 Ocean Dr, Newport Beach, CA	2022-02-11	Master Technician	69000.00	2
18	Nancy Walker	nancy.w@sunsetmotors.com	555-200-2008	505 Coast Hwy, Huntington Beach, CA	2022-10-24	Service Advisor	62000.00	2
19	Andrew Hall	andrew.h@sunsetmotors.com	555-200-2009	606 Beach Blvd, Costa Mesa, CA	2023-03-18	Detailer	46000.00	2
20	Jennifer Allen	jennifer.a@sunsetmotors.com	555-200-2010	707 Harbor Dr, Santa Ana, CA	2023-07-05	Receptionist	49000.00	2
21	Joseph Young	joseph.y@lakesideauto.com	555-300-3001	123 Lakeview Dr, Chicago, IL	2016-09-12	General Manager	87000.00	3
22	Margaret Hernandez	margaret.h@lakesideauto.com	555-300-3002	456 Michigan Ave, Evanston, IL	2017-11-25	Sales Manager	73000.00	3
23	Charles King	charles.k@lakesideauto.com	555-300-3003	789 Wacker Dr, Oak Park, IL	2018-07-18	Senior Sales Associate	66000.00	3
24	Susan Wright	susan.w@lakesideauto.com	555-300-3004	101 State St, Naperville, IL	2019-03-05	Sales Associate	56000.00	3
25	Thomas Lopez	thomas.l@lakesideauto.com	555-300-3005	202 Clark St, Schaumburg, IL	2019-12-20	Finance Manager	80000.00	3
26	Dorothy Hill	dorothy.h@lakesideauto.com	555-300-3006	303 Madison St, Aurora, IL	2020-08-14	Service Manager	77000.00	3
27	Daniel Scott	daniel.s@lakesideauto.com	555-300-3007	404 Washington Blvd, Joliet, IL	2021-04-27	Master Technician	70000.00	3
28	Lisa Green	lisa.g@lakesideauto.com	555-300-3008	505 Lincoln Ave, Arlington Heights, IL	2021-11-30	Service Advisor	63000.00	3
29	Paul Adams	paul.a@lakesideauto.com	555-300-3009	606 Roosevelt Rd, Bolingbrook, IL	2022-06-15	Detailer	47000.00	3
30	Karen Nelson	karen.n@lakesideauto.com	555-300-3010	707 Ogden Ave, Downers Grove, IL	2023-01-22	Receptionist	50000.00	3
31	Christopher Baker	chris.b@citymotors.com	555-400-4001	123 Main St, Houston, TX	2015-12-05	General Manager	90000.00	4
32	Betty Gonzalez	betty.g@citymotors.com	555-400-4002	456 Kirby Dr, Katy, TX	2017-02-18	Sales Manager	75000.00	4
33	Mark Carter	mark.c@citymotors.com	555-400-4003	789 Westheimer Rd, Sugar Land, TX	2017-10-11	Senior Sales Associate	68000.00	4
34	Donna Perez	donna.p@citymotors.com	555-400-4004	101 Memorial Dr, The Woodlands, TX	2018-06-24	Sales Associate	58000.00	4
35	Steven Roberts	steven.r@citymotors.com	555-400-4005	202 Post Oak Blvd, Pearland, TX	2019-03-09	Finance Manager	82000.00	4
36	Carol Turner	carol.t@citymotors.com	555-400-4006	303 Richmond Ave, Spring, TX	2019-11-22	Service Manager	79000.00	4
37	George Phillips	george.p@citymotors.com	555-400-4007	404 Shepherd Dr, Cypress, TX	2020-07-15	Master Technician	72000.00	4
38	Rebecca Campbell	rebecca.c@citymotors.com	555-400-4008	505 San Felipe St, Kingwood, TX	2021-02-28	Service Advisor	65000.00	4
39	Kenneth Parker	kenneth.p@citymotors.com	555-400-4009	606 Bellaire Blvd, Missouri City, TX	2021-10-11	Detailer	49000.00	4
40	Sharon Evans	sharon.e@citymotors.com	555-400-4010	707 Gessner Rd, Friendswood, TX	2022-05-26	Receptionist	52000.00	4
41	Joshua Edwards	joshua.e@valleycars.com	555-500-5001	123 Central Ave, Phoenix, AZ	2018-01-20	General Manager	86000.00	5
42	Michelle Collins	michelle.c@valleycars.com	555-500-5002	456 Camelback Rd, Scottsdale, AZ	2019-04-03	Sales Manager	71000.00	5
43	Andrew Stewart	andrew.s@valleycars.com	555-500-5003	789 Indian School Rd, Tempe, AZ	2020-01-16	Senior Sales Associate	64000.00	5
44	Laura Sanchez	laura.s@valleycars.com	555-500-5004	101 Thomas Rd, Mesa, AZ	2020-09-29	Sales Associate	54000.00	5
45	Ryan Morris	ryan.m@valleycars.com	555-500-5005	202 Southern Ave, Chandler, AZ	2021-06-12	Finance Manager	77000.00	5
46	Deborah Rogers	deborah.r@valleycars.com	555-500-5006	303 Baseline Rd, Glendale, AZ	2022-02-25	Service Manager	74000.00	5
47	Jacob Reed	jacob.r@valleycars.com	555-500-5007	404 McDowell Rd, Peoria, AZ	2022-10-08	Master Technician	67000.00	5
48	Kimberly Cook	kimberly.c@valleycars.com	555-500-5008	505 Bell Rd, Surprise, AZ	2023-05-22	Service Advisor	60000.00	5
49	Gary Morgan	gary.m@valleycars.com	555-500-5009	606 Dunlap Ave, Avondale, AZ	2023-11-14	Detailer	44000.00	5
50	Angela Bell	angela.b@valleycars.com	555-500-5010	707 Northern Ave, Goodyear, AZ	2024-02-27	Receptionist	47000.00	5
51	Brandon Murphy	brandon.m@premiumautos.com	555-600-6001	123 Market St, Philadelphia, PA	2017-07-15	General Manager	89000.00	6
52	Amy Bailey	amy.b@premiumautos.com	555-600-6002	456 Chestnut St, Conshohocken, PA	2018-10-28	Sales Manager	74000.00	6
53	Eric Rivera	eric.r@premiumautos.com	555-600-6003	789 Walnut St, King of Prussia, PA	2019-06-21	Senior Sales Associate	67000.00	6
54	Melissa Cooper	melissa.c@premiumautos.com	555-600-6004	101 Broad St, Radnor, PA	2020-03-04	Sales Associate	57000.00	6
55	Stephen Richardson	stephen.r@premiumautos.com	555-600-6005	202 Spruce St, Wayne, PA	2020-11-17	Finance Manager	81000.00	6
56	Ruth Cox	ruth.c@premiumautos.com	555-600-6006	303 Locust St, Bryn Mawr, PA	2021-07-30	Service Manager	78000.00	6
57	Frank Howard	frank.h@premiumautos.com	555-600-6007	404 Pine St, Haverford, PA	2022-04-13	Master Technician	71000.00	6
58	Brenda Ward	brenda.w@premiumautos.com	555-600-6008	505 Cherry St, Malvern, PA	2022-12-26	Service Advisor	64000.00	6
59	Scott Torres	scott.t@premiumautos.com	555-600-6009	606 Willow St, Berwyn, PA	2023-08-09	Detailer	48000.00	6
60	Virginia Peterson	virginia.p@premiumautos.com	555-600-6010	707 Maple St, Exton, PA	2024-01-22	Receptionist	51000.00	6
61	Gregory Gray	gregory.g@eliteautomotive.com	555-700-7001	123 Commerce St, San Antonio, TX	2016-10-10	General Manager	88000.00	7
62	Heather James	heather.j@eliteautomotive.com	555-700-7002	456 Houston St, New Braunfels, TX	2018-01-23	Sales Manager	73000.00	7
63	Samuel Watson	samuel.w@eliteautomotive.com	555-700-7003	789 Navarro St, San Marcos, TX	2018-09-16	Senior Sales Associate	66000.00	7
64	Debra Brooks	debra.b@eliteautomotive.com	555-700-7004	101 Alamo St, Seguin, TX	2019-05-29	Sales Associate	56000.00	7
65	Benjamin Kelly	benjamin.k@eliteautomotive.com	555-700-7005	202 River St, Boerne, TX	2020-02-11	Finance Manager	80000.00	7
66	Janice Sanders	janice.s@eliteautomotive.com	555-700-7006	303 Park St, Schertz, TX	2020-10-24	Service Manager	77000.00	7
67	Patrick Price	patrick.p@eliteautomotive.com	555-700-7007	404 Hill St, Cibolo, TX	2021-07-07	Master Technician	70000.00	7
68	Carolyn Bennett	carolyn.b@eliteautomotive.com	555-700-7008	505 Valley St, Universal City, TX	2022-03-20	Service Advisor	63000.00	7
69	Alexander Wood	alexander.w@eliteautomotive.com	555-700-7009	606 Ridge St, Live Oak, TX	2022-11-02	Detailer	47000.00	7
70	Rachel Barnes	rachel.b@eliteautomotive.com	555-700-7010	707 Summit St, Converse, TX	2023-06-15	Receptionist	50000.00	7
71	Jeremy Ross	jeremy.r@coastmotors.com	555-800-8001	123 Ocean Dr, San Diego, CA	2019-02-05	General Manager	87000.00	8
72	Megan Henderson	megan.h@coastmotors.com	555-800-8002	456 Harbor Blvd, Carlsbad, CA	2020-05-18	Sales Manager	72000.00	8
73	Nathan Coleman	nathan.c@coastmotors.com	555-800-8003	789 Coast Hwy, Encinitas, CA	2021-01-11	Senior Sales Associate	65000.00	8
74	Amber Jenkins	amber.j@coastmotors.com	555-800-8004	101 Pacific St, Oceanside, CA	2021-09-24	Sales Associate	55000.00	8
75	Kyle Perry	kyle.p@coastmotors.com	555-800-8005	202 Beach Rd, Vista, CA	2022-06-07	Finance Manager	79000.00	8
76	Christina Powell	christina.p@coastmotors.com	555-800-8006	303 Sunset Ave, Escondido, CA	2023-02-20	Service Manager	76000.00	8
77	Aaron Long	aaron.l@coastmotors.com	555-800-8007	404 Wave St, San Marcos, CA	2023-10-03	Master Technician	69000.00	8
78	Tiffany Hughes	tiffany.h@coastmotors.com	555-800-8008	505 Surf Dr, Poway, CA	2024-03-17	Service Advisor	62000.00	8
79	Bryan Flores	bryan.f@coastmotors.com	555-800-8009	606 Sand St, Ramona, CA	2024-07-30	Detailer	46000.00	8
80	Stephanie Washington	stephanie.w@coastmotors.com	555-800-8010	707 Shell St, Santee, CA	2024-11-12	Receptionist	49000.00	8
81	Aaron Butler	aaron.b@metromotors.com	555-900-9001	123 Main St, Dallas, TX	2018-04-12	General Manager	85000.00	9
82	Rebecca Simmons	rebecca.s@metromotors.com	555-900-9002	456 Elm St, Fort Worth, TX	2019-07-25	Sales Manager	71000.00	9
83	Peter Foster	peter.f@metromotors.com	555-900-9003	789 Oak St, Arlington, TX	2020-03-18	Senior Sales Associate	64000.00	9
84	Emma Gonzales	emma.g@metromotors.com	555-900-9004	101 Pine St, Plano, TX	2020-11-30	Sales Associate	54000.00	9
85	Walter Bryant	walter.b@metromotors.com	555-900-9005	202 Cedar St, Garland, TX	2021-08-13	Finance Manager	78000.00	9
86	Katherine Russell	katherine.r@metromotors.com	555-900-9006	303 Maple St, Irving, TX	2022-04-26	Service Manager	75000.00	9
87	Dennis Griffin	dennis.g@metromotors.com	555-900-9007	404 Walnut St, Grand Prairie, TX	2023-01-08	Master Technician	68000.00	9
88	Shirley Diaz	shirley.d@metromotors.com	555-900-9008	505 Birch St, Mesquite, TX	2023-09-21	Service Advisor	61000.00	9
89	Patrick Hamilton	patrick.h@metromotors.com	555-900-9009	606 Ash St, Carrollton, TX	2024-04-04	Detailer	45000.00	9
90	Anna Graham	anna.g@metromotors.com	555-900-9010	707 Spruce St, Richardson, TX	2024-10-17	Receptionist	48000.00	9
91	Scott Wallace	scott.w@sunbeltcars.com	555-010-0101	123 Peachtree St, Atlanta, GA	2017-11-08	General Manager	86000.00	10
92	Virginia Owens	virginia.o@sunbeltcars.com	555-010-0102	456 Piedmont Ave, Sandy Springs, GA	2019-02-21	Sales Manager	72000.00	10
93	Eugene Alvarez	eugene.a@sunbeltcars.com	555-010-0103	789 Northside Dr, Roswell, GA	2019-10-14	Senior Sales Associate	65000.00	10
94	Marie Weaver	marie.w@sunbeltcars.com	555-010-0104	101 Buckhead Ln, Alpharetta, GA	2020-06-27	Sales Associate	55000.00	10
95	Wayne Gordon	wayne.g@sunbeltcars.com	555-010-0105	202 Lenox Rd, Marietta, GA	2021-03-12	Finance Manager	79000.00	10
96	Judith Snyder	judith.s@sunbeltcars.com	555-010-0106	303 Ponce de Leon Ave, Dunwoody, GA	2021-11-25	Service Manager	76000.00	10
97	Ralph Hart	ralph.h@sunbeltcars.com	555-010-0107	404 Buford Hwy, Johns Creek, GA	2022-08-08	Master Technician	69000.00	10
98	Beverly Cunningham	beverly.c@sunbeltcars.com	555-010-0108	505 Spring St, Smyrna, GA	2023-04-21	Service Advisor	62000.00	10
99	Roy Hunt	roy.h@sunbeltcars.com	555-010-0109	606 Peachtree Battle Ave, Peachtree City, GA	2023-12-04	Detailer	46000.00	10
100	Denise Black	denise.b@sunbeltcars.com	555-010-0110	707 West Paces Ferry Rd, Milton, GA	2024-05-17	Receptionist	49000.00	10
\.


--
-- Data for Name: invoice; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.invoice (invoice_id, sale_id, issue_date, due_date, status, notes) FROM stdin;
1	201	2023-01-05	2023-01-20	Paid	Standard order - no issues
2	202	2023-01-06	2023-01-21	Paid	Urgent delivery requested
3	203	2023-01-07	2023-01-22	Paid	Customer requested additional documentation
4	204	2023-01-08	2023-01-23	Paid	Bulk order discount applied
5	205	2023-01-09	2023-01-24	Paid	Repeat customer
6	206	2023-01-10	2023-01-25	Paid	Special packaging required
7	207	2023-01-11	2023-01-26	Paid	International shipment
8	208	2023-01-12	2023-01-27	Paid	Customer will pick up
9	209	2023-01-13	2023-01-28	Paid	Corporate account
10	210	2023-01-14	2023-01-29	Paid	First-time customer
11	211	2023-01-15	2023-01-30	Paid	High-value order
12	212	2023-01-16	2023-01-31	Paid	Customer requested split shipment
13	213	2023-01-17	2023-02-01	Paid	Expedited shipping
14	214	2023-01-18	2023-02-02	Paid	Government contract
15	215	2023-01-19	2023-02-03	Paid	Educational discount applied
16	216	2023-01-20	2023-02-04	Paid	Customer provided PO# 4512
17	217	2023-01-21	2023-02-05	Paid	Non-profit organization
18	218	2023-01-22	2023-02-06	Paid	Backorder items included
19	219	2023-01-23	2023-02-07	Paid	Customer requested signature confirmation
20	220	2023-01-24	2023-02-08	Paid	VIP customer
21	221	2023-01-25	2023-02-09	Paid	Holiday promotion applied
22	222	2023-01-26	2023-02-10	Paid	Damaged goods replacement
23	223	2023-01-27	2023-02-11	Paid	Custom order
24	224	2023-01-28	2023-02-12	Paid	Customer credit applied
25	225	2023-01-29	2023-02-13	Paid	Will call order
26	226	2023-01-30	2023-02-14	Paid	Valentine's Day special
27	227	2023-01-31	2023-02-15	Paid	Installation included
28	228	2023-02-01	2023-02-16	Paid	Trade show order
29	229	2023-02-02	2023-02-17	Paid	Customer requested tracking
30	230	2023-02-03	2023-02-18	Paid	Wholesale account
31	231	2023-02-04	2023-02-19	Paid	Partial shipment sent
32	232	2023-02-05	2023-02-20	Paid	Customer provided tax exemption
33	233	2023-02-06	2023-02-21	Paid	Emergency order
34	234	2023-02-07	2023-02-22	Paid	Sample order
35	235	2023-02-08	2023-02-23	Paid	Contract pricing applied
36	236	2023-02-09	2023-02-24	Paid	Customer requested invoice by email
37	237	2023-02-10	2023-02-25	Paid	Warranty replacement
38	238	2023-02-11	2023-02-26	Paid	Year-end clearance
39	239	2023-02-12	2023-02-27	Paid	Customer requested COD
40	240	2023-02-13	2023-02-28	Paid	Volume discount applied
41	241	2023-02-14	2023-03-01	Paid	Gift wrapping requested
42	242	2023-02-15	2023-03-02	Paid	Drop shipment to customer
43	243	2023-02-16	2023-03-03	Paid	Customer credit on file
44	244	2023-02-17	2023-03-04	Paid	Trade-in included
45	245	2023-02-18	2023-03-05	Paid	Special financing terms
46	246	2023-02-19	2023-03-06	Paid	Customer requested rush processing
47	247	2023-02-20	2023-03-07	Paid	Defective item replacement
48	248	2023-02-21	2023-03-08	Paid	Seasonal promotion
49	249	2023-02-22	2023-03-09	Paid	Customer provided own shipping
50	250	2023-02-23	2023-03-10	Paid	Price match guarantee
51	251	2023-02-24	2023-03-11	Paid	Bulk shipping discount
52	252	2023-02-25	2023-03-12	Paid	Customer requested proforma invoice
53	253	2023-02-26	2023-03-13	Paid	Special handling required
54	254	2023-02-27	2023-03-14	Paid	Customer loyalty discount
55	255	2023-02-28	2023-03-15	Paid	End-of-month special
56	256	2023-03-01	2023-03-16	Paid	New product launch
57	257	2023-03-02	2023-03-17	Paid	Customer requested extended terms
58	258	2023-03-03	2023-03-18	Paid	Installation scheduled
59	259	2023-03-04	2023-03-19	Paid	Trade discount applied
60	260	2023-03-05	2023-03-20	Paid	Customer training included
61	261	2023-03-06	2023-03-21	Paid	Multi-location delivery
62	262	2023-03-07	2023-03-22	Paid	Customs documentation required
63	263	2023-03-08	2023-03-23	Paid	Customer provided shipping labels
64	264	2023-03-09	2023-03-24	Paid	Extended warranty purchased
65	265	2023-03-10	2023-03-25	Paid	Customer requested onsite demo
66	266	2023-03-11	2023-03-26	Paid	Service contract included
67	267	2023-03-12	2023-03-27	Paid	Annual maintenance agreement
68	268	2023-03-13	2023-03-28	Paid	Customer referral
69	269	2023-03-14	2023-03-29	Paid	Product recall replacement
70	270	2023-03-15	2023-03-30	Paid	Inventory clearance
71	271	2023-03-16	2023-03-31	Paid	Customer requested credit memo
72	272	2023-03-17	2023-04-01	Paid	Special event order
73	273	2023-03-18	2023-04-02	Paid	Customer anniversary discount
74	274	2023-03-19	2023-04-03	Paid	Software license renewal
75	275	2023-03-20	2023-04-04	Paid	Customer requested price breakdown
76	276	2023-03-21	2023-04-05	Paid	Consignment inventory
77	277	2023-03-22	2023-04-06	Paid	Customer provided purchase order
78	278	2023-03-23	2023-04-07	Paid	Rebate applied
79	279	2023-03-24	2023-04-08	Paid	Customer requested tax separate
80	280	2023-03-25	2023-04-09	Paid	Employee purchase
81	281	2023-03-26	2023-04-10	Paid	Customer credit check required
82	282	2023-03-27	2023-04-11	Paid	Special packaging materials
83	283	2023-03-28	2023-04-12	Paid	Customer requested Saturday delivery
84	284	2023-03-29	2023-04-13	Paid	Hazardous materials fee
85	285	2023-03-30	2023-04-14	Paid	Customer requested assembly
86	286	2023-03-31	2023-04-15	Paid	End-of-quarter promotion
87	287	2023-04-01	2023-04-16	Paid	April Fools special
88	288	2023-04-02	2023-04-17	Paid	Customer requested early payment discount
89	289	2023-04-03	2023-04-18	Paid	Discontinued product sale
90	290	2023-04-04	2023-04-19	Paid	Customer requested product training
91	291	2023-04-05	2023-04-20	Paid	Floor model discount
92	292	2023-04-06	2023-04-21	Paid	Customer requested extended warranty
93	293	2023-04-07	2023-04-22	Paid	Open box special
94	294	2023-04-08	2023-04-23	Paid	Customer requested service call
95	295	2023-04-09	2023-04-24	Paid	Trade-up program
96	296	2023-04-10	2023-04-25	Paid	Customer requested product demo
97	297	2023-04-11	2023-04-26	Paid	B-stock sale
98	298	2023-04-12	2023-04-27	Paid	Customer requested lease option
99	299	2023-04-13	2023-04-28	Paid	Price protection adjustment
100	300	2023-04-14	2023-04-29	Paid	Customer requested expedited processing
106	307	2025-07-02	2025-08-01	Paid	\N
107	308	2025-07-11	2025-08-10	Paid	\N
108	\N	2025-07-05	2025-07-05	Completed	TEST DRIVE | Customer: Gavin Kahanda | Duration: 45 mins | First-time buyer, wants to test SUV
110	\N	2025-07-05	2025-07-05	Completed	TEST DRIVE | Customer: Gavin Kahanda | Duration: 45 mins | First-time buyer, wants to test SUV
111	311	2025-08-11	2025-09-10	Paid	\N
\.


--
-- Data for Name: payment; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.payment (payment_id, sale_id, payment_type, amount, payment_date, transaction_id) FROM stdin;
1	201	Credit Card	125.50	2023-01-05	\N
2	202	Cash	89.99	2023-01-06	\N
3	203	Debit Card	210.00	2023-01-07	\N
4	204	Bank Transfer	350.75	2023-01-08	\N
5	205	Credit Card	42.30	2023-01-09	\N
6	206	Cash	175.20	2023-01-10	\N
7	207	PayPal	230.00	2023-01-11	\N
8	208	Debit Card	68.45	2023-01-12	\N
9	209	Credit Card	199.99	2023-01-13	\N
10	210	Cash	55.25	2023-01-14	\N
11	211	Bank Transfer	420.50	2023-01-15	\N
12	212	Credit Card	78.30	2023-01-16	\N
13	213	Debit Card	145.75	2023-01-17	\N
14	214	PayPal	299.00	2023-01-18	\N
15	215	Cash	62.40	2023-01-19	\N
16	216	Credit Card	185.60	2023-01-20	\N
17	217	Bank Transfer	510.25	2023-01-21	\N
18	218	Debit Card	73.90	2023-01-22	\N
19	219	Cash	225.30	2023-01-23	\N
20	220	Credit Card	99.95	2023-01-24	\N
21	221	PayPal	175.00	2023-01-25	\N
22	222	Debit Card	47.80	2023-01-26	\N
23	223	Cash	310.45	2023-01-27	\N
24	224	Bank Transfer	199.50	2023-01-28	\N
25	225	Credit Card	88.25	2023-01-29	\N
26	226	Cash	135.75	2023-01-30	\N
27	227	Debit Card	265.00	2023-01-31	\N
28	228	Credit Card	112.40	2023-02-01	\N
29	229	PayPal	78.90	2023-02-02	\N
30	230	Cash	420.30	2023-02-03	\N
31	231	Bank Transfer	155.75	2023-02-04	\N
32	232	Debit Card	92.50	2023-02-05	\N
33	233	Credit Card	205.00	2023-02-06	\N
34	234	Cash	67.25	2023-02-07	\N
35	235	PayPal	188.40	2023-02-08	\N
36	236	Debit Card	245.60	2023-02-09	\N
37	237	Credit Card	133.75	2023-02-10	\N
38	238	Bank Transfer	299.99	2023-02-11	\N
39	239	Cash	54.30	2023-02-12	\N
40	240	Debit Card	175.25	2023-02-13	\N
41	241	Credit Card	210.50	2023-02-14	\N
42	242	PayPal	88.75	2023-02-15	\N
43	243	Cash	325.00	2023-02-16	\N
44	244	Bank Transfer	142.40	2023-02-17	\N
45	245	Debit Card	97.90	2023-02-18	\N
46	246	Credit Card	185.30	2023-02-19	\N
47	247	Cash	230.75	2023-02-20	\N
48	248	PayPal	115.00	2023-02-21	\N
49	249	Debit Card	265.25	2023-02-22	\N
50	250	Credit Card	72.50	2023-02-23	\N
51	251	Bank Transfer	410.40	2023-02-24	\N
52	252	Cash	98.75	2023-02-25	\N
53	253	Debit Card	155.00	2023-02-26	\N
54	254	Credit Card	199.30	2023-02-27	\N
55	255	PayPal	67.90	2023-02-28	\N
56	256	Cash	280.25	2023-03-01	\N
57	257	Bank Transfer	122.50	2023-03-02	\N
58	258	Debit Card	195.75	2023-03-03	\N
59	259	Credit Card	88.40	2023-03-04	\N
60	260	Cash	245.00	2023-03-05	\N
61	261	PayPal	133.25	2023-03-06	\N
62	262	Debit Card	310.90	2023-03-07	\N
63	263	Credit Card	77.50	2023-03-08	\N
64	264	Bank Transfer	225.75	2023-03-09	\N
65	265	Cash	142.00	2023-03-10	\N
66	266	Debit Card	98.30	2023-03-11	\N
67	267	Credit Card	175.25	2023-03-12	\N
68	268	PayPal	265.40	2023-03-13	\N
69	269	Cash	112.75	2023-03-14	\N
70	270	Bank Transfer	199.50	2023-03-15	\N
71	271	Debit Card	87.90	2023-03-16	\N
72	272	Credit Card	230.00	2023-03-17	\N
73	273	Cash	155.25	2023-03-18	\N
74	274	PayPal	68.50	2023-03-19	\N
75	275	Debit Card	295.75	2023-03-20	\N
76	276	Credit Card	122.40	2023-03-21	\N
77	277	Bank Transfer	188.00	2023-03-22	\N
78	278	Cash	97.25	2023-03-23	\N
79	279	Debit Card	210.90	2023-03-24	\N
80	280	Credit Card	145.50	2023-03-25	\N
81	281	PayPal	275.75	2023-03-26	\N
82	282	Cash	88.00	2023-03-27	\N
83	283	Bank Transfer	165.25	2023-03-28	\N
84	284	Debit Card	112.90	2023-03-29	\N
85	285	Credit Card	199.50	2023-03-30	\N
86	286	Cash	230.75	2023-03-31	\N
87	287	PayPal	77.25	2023-04-01	\N
88	288	Debit Card	310.00	2023-04-02	\N
89	289	Credit Card	142.40	2023-04-03	\N
90	290	Bank Transfer	98.75	2023-04-04	\N
91	291	Cash	185.50	2023-04-05	\N
92	292	Debit Card	265.25	2023-04-06	\N
93	293	Credit Card	115.90	2023-04-07	\N
94	294	PayPal	225.00	2023-04-08	\N
95	295	Cash	155.75	2023-04-09	\N
96	296	Bank Transfer	72.25	2023-04-10	\N
97	297	Debit Card	199.50	2023-04-11	\N
98	298	Credit Card	245.90	2023-04-12	\N
99	299	Cash	88.75	2023-04-13	\N
100	300	PayPal	175.00	2023-04-14	\N
105	307	Cash	25800.00	2025-07-02	\N
106	308	Cash	26400.00	2025-07-11	\N
107	\N	Test Drive	0.00	2025-07-05	\N
109	\N	Test Drive	0.00	2025-07-05	\N
110	311	Cash	26400.00	2025-08-11	\N
\.


--
-- Data for Name: sale; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.sale (sale_id, reg_no, customer_id, employee_id, sale_date, sale_price, discount_applied, tax_amount, total_amount) FROM stdin;
201	ABC123	1	5	2023-01-05	24000.00	1000.00	1840.00	25840.00
202	XYZ789	2	8	2023-01-12	32000.00	1500.00	2440.00	34440.00
203	DEF456	3	12	2023-01-18	18500.00	500.00	1440.00	19940.00
204	GHI789	4	15	2023-01-22	42000.00	2000.00	3200.00	45200.00
205	JKL012	5	3	2023-01-27	27500.00	750.00	2140.00	29640.00
206	MNO345	6	7	2023-02-03	38000.00	1200.00	2944.00	40944.00
207	PQR678	7	9	2023-02-09	22500.00	600.00	1752.00	24252.00
208	STU901	8	11	2023-02-14	52000.00	2500.00	3960.00	55960.00
209	VWX234	9	14	2023-02-20	31000.00	1000.00	2400.00	33400.00
210	YZA567	10	2	2023-02-25	19500.00	500.00	1520.00	21020.00
211	BCD890	11	6	2023-03-04	45000.00	1800.00	3456.00	48456.00
212	EFG123	12	10	2023-03-10	28000.00	800.00	2176.00	30176.00
213	HIJ456	13	13	2023-03-16	36000.00	1100.00	2792.00	38792.00
214	KLM789	14	1	2023-03-22	19500.00	450.00	1524.00	21024.00
215	NOP012	15	4	2023-03-28	55000.00	3000.00	4160.00	59160.00
216	QRS345	16	8	2023-04-05	23000.00	700.00	1784.00	24784.00
217	TUV678	17	12	2023-04-11	42000.00	2000.00	3200.00	45200.00
218	WXY901	18	15	2023-04-17	31000.00	1000.00	2400.00	33400.00
219	ZAB234	19	3	2023-04-23	18500.00	500.00	1440.00	19940.00
220	CDE567	20	7	2023-04-29	48000.00	2200.00	3664.00	51664.00
221	FGH890	21	9	2023-05-06	27000.00	900.00	2088.00	29088.00
222	IJK123	22	11	2023-05-12	39000.00	1500.00	3000.00	42000.00
223	LMN456	23	14	2023-05-18	22000.00	600.00	1712.00	23712.00
224	OPQ789	24	2	2023-05-24	53000.00	2800.00	4016.00	57016.00
225	RST012	25	6	2023-05-30	35000.00	1200.00	2704.00	37704.00
226	UVW345	26	10	2023-06-07	24000.00	800.00	1856.00	25856.00
227	XYZ678	27	13	2023-06-13	41000.00	1800.00	3136.00	44136.00
228	ABC901	28	1	2023-06-19	29000.00	1000.00	2240.00	31240.00
229	DEF234	29	4	2023-06-25	19500.00	400.00	1528.00	21028.00
230	GHI567	30	8	2023-06-30	46000.00	2100.00	3512.00	49512.00
231	JKL890	31	12	2023-07-07	32000.00	1200.00	2464.00	34464.00
232	MNO123	32	15	2023-07-14	22500.00	600.00	1752.00	24252.00
233	PQR456	33	3	2023-07-21	38000.00	1500.00	2920.00	40920.00
234	STU789	34	7	2023-07-28	52000.00	2500.00	3960.00	55960.00
235	VWX012	35	9	2023-08-04	27000.00	900.00	2088.00	29088.00
236	YZA345	36	11	2023-08-11	42000.00	2000.00	3200.00	45200.00
237	BCD678	37	14	2023-08-18	31000.00	1000.00	2400.00	33400.00
238	EFG901	38	2	2023-08-25	19500.00	500.00	1520.00	21020.00
239	HIJ234	39	6	2023-08-31	48000.00	2200.00	3664.00	51664.00
240	KLM567	40	10	2023-09-08	35000.00	1200.00	2704.00	37704.00
241	NOP890	41	13	2023-09-15	24000.00	800.00	1856.00	25856.00
242	QRS123	42	1	2023-09-22	41000.00	1800.00	3136.00	44136.00
243	TUV456	43	4	2023-09-29	29000.00	1000.00	2240.00	31240.00
244	WXY789	44	8	2023-10-06	19500.00	400.00	1528.00	21028.00
245	ZAB012	45	12	2023-10-13	46000.00	2100.00	3512.00	49512.00
246	CDE345	46	15	2023-10-20	32000.00	1200.00	2464.00	34464.00
247	FGH678	47	3	2023-10-27	22500.00	600.00	1752.00	24252.00
248	IJK901	48	7	2023-11-03	38000.00	1500.00	2920.00	40920.00
249	LMN234	49	9	2023-11-10	52000.00	2500.00	3960.00	55960.00
250	OPQ567	50	11	2023-11-17	27000.00	900.00	2088.00	29088.00
251	RST890	51	14	2023-11-24	42000.00	2000.00	3200.00	45200.00
252	UVW123	52	2	2023-12-01	31000.00	1000.00	2400.00	33400.00
253	XYZ456	53	6	2023-12-08	19500.00	500.00	1520.00	21020.00
254	ABC789	54	10	2023-12-15	48000.00	2200.00	3664.00	51664.00
255	DEF012	55	13	2023-12-22	35000.00	1200.00	2704.00	37704.00
256	GHI345	56	1	2023-12-29	24000.00	800.00	1856.00	25856.00
257	JKL678	57	4	2024-01-05	41000.00	1800.00	3136.00	44136.00
258	MNO901	58	8	2024-01-12	29000.00	1000.00	2240.00	31240.00
259	PQR234	59	12	2024-01-19	19500.00	400.00	1528.00	21028.00
260	STU567	60	15	2024-01-26	46000.00	2100.00	3512.00	49512.00
261	VWX890	61	3	2024-02-02	32000.00	1200.00	2464.00	34464.00
262	YZA123	62	7	2024-02-09	22500.00	600.00	1752.00	24252.00
263	BCD456	63	9	2024-02-16	38000.00	1500.00	2920.00	40920.00
264	EFG789	64	11	2024-02-23	52000.00	2500.00	3960.00	55960.00
265	HIJ012	65	14	2024-03-01	27000.00	900.00	2088.00	29088.00
266	KLM345	66	2	2024-03-08	42000.00	2000.00	3200.00	45200.00
267	NOP678	67	6	2024-03-15	31000.00	1000.00	2400.00	33400.00
268	QRS901	68	10	2024-03-22	19500.00	500.00	1520.00	21020.00
269	TUV234	69	13	2024-03-29	48000.00	2200.00	3664.00	51664.00
270	WXY567	70	1	2024-04-05	35000.00	1200.00	2704.00	37704.00
271	ZAB890	71	4	2024-04-12	24000.00	800.00	1856.00	25856.00
272	CDE123	72	8	2024-04-19	41000.00	1800.00	3136.00	44136.00
273	FGH456	73	12	2024-04-26	29000.00	1000.00	2240.00	31240.00
274	IJK789	74	15	2024-05-03	19500.00	400.00	1528.00	21028.00
275	LMN012	75	3	2024-05-10	46000.00	2100.00	3512.00	49512.00
276	OPQ345	76	7	2024-05-17	32000.00	1200.00	2464.00	34464.00
277	RST678	77	9	2024-05-24	22500.00	600.00	1752.00	24252.00
278	UVW901	78	11	2024-05-31	38000.00	1500.00	2920.00	40920.00
279	XYZ234	79	14	2024-06-07	52000.00	2500.00	3960.00	55960.00
280	ABC567	80	2	2024-06-14	27000.00	900.00	2088.00	29088.00
281	DEF890	81	6	2024-06-21	42000.00	2000.00	3200.00	45200.00
282	GHI123	82	10	2024-06-28	31000.00	1000.00	2400.00	33400.00
283	JKL456	83	13	2024-07-05	19500.00	500.00	1520.00	21020.00
284	MNO789	84	1	2024-07-12	48000.00	2200.00	3664.00	51664.00
285	PQR012	85	4	2024-07-19	35000.00	1200.00	2704.00	37704.00
286	STU345	86	8	2024-07-26	24000.00	800.00	1856.00	25856.00
287	VWX678	87	12	2024-08-02	41000.00	1800.00	3136.00	44136.00
288	YZA901	88	15	2024-08-09	29000.00	1000.00	2240.00	31240.00
289	BCD234	89	3	2024-08-16	19500.00	400.00	1528.00	21028.00
290	EFG567	90	7	2024-08-23	46000.00	2100.00	3512.00	49512.00
291	HIJ890	91	9	2024-08-30	32000.00	1200.00	2464.00	34464.00
292	KLM123	92	11	2024-09-06	22500.00	600.00	1752.00	24252.00
293	NOP456	93	14	2024-09-13	38000.00	1500.00	2920.00	40920.00
294	QRS789	94	2	2024-09-20	52000.00	2500.00	3960.00	55960.00
295	TUV012	95	6	2024-09-27	27000.00	900.00	2088.00	29088.00
296	WXY345	96	10	2024-10-04	42000.00	2000.00	3200.00	45200.00
297	ZAB678	97	13	2024-10-11	31000.00	1000.00	2400.00	33400.00
298	CDE901	98	1	2024-10-18	19500.00	500.00	1520.00	21020.00
299	FGH234	99	4	2024-10-25	48000.00	2200.00	3664.00	51664.00
300	IJK567	100	8	2024-10-31	35000.00	1200.00	2704.00	37704.00
301	ABC123	1	2	2025-06-11	25000.00	1000.00	1500.00	25500.00
304	CDE901	15	5	2025-06-26	25000.00	1000.00	1500.00	25500.00
307	UVW789	1	1	2025-07-02	25000.00	1000.00	1800.00	25800.00
308	DEF678	1	1	2025-07-11	25000.00	1000.00	2400.00	26400.00
309	GHI901	15	5	2025-08-11	25000.00	1000.00	1500.00	25500.00
310	ABC345	15	5	2025-08-11	25000.00	1000.00	1500.00	25500.00
100	LMN890	1	1	2025-06-26	25000.00	\N	\N	\N
311	OPQ123	1	1	2025-08-11	25000.00	1000.00	2400.00	26400.00
\.


--
-- Name: User_user_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public."User_user_id_seq"', 100, true);


--
-- Name: carbrand_brand_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.carbrand_brand_id_seq', 114, true);


--
-- Name: carmodel_model_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.carmodel_model_id_seq', 121, true);


--
-- Name: customer_customer_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.customer_customer_id_seq', 104, true);


--
-- Name: dealer_dealer_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.dealer_dealer_id_seq', 100, true);


--
-- Name: employee_employee_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.employee_employee_id_seq', 100, true);


--
-- Name: invoice_invoice_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.invoice_invoice_id_seq', 111, true);


--
-- Name: payment_payment_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.payment_payment_id_seq', 110, true);


--
-- Name: sale_sale_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.sale_sale_id_seq', 311, true);


--
-- Name: User User_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public."User"
    ADD CONSTRAINT "User_pkey" PRIMARY KEY (user_id);


--
-- Name: User User_username_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public."User"
    ADD CONSTRAINT "User_username_key" UNIQUE (username);


--
-- Name: car car_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.car
    ADD CONSTRAINT car_pkey PRIMARY KEY (reg_no);


--
-- Name: carbrand carbrand_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.carbrand
    ADD CONSTRAINT carbrand_pkey PRIMARY KEY (brand_id);


--
-- Name: carmodel carmodel_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.carmodel
    ADD CONSTRAINT carmodel_pkey PRIMARY KEY (model_id);


--
-- Name: customer customer_email_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.customer
    ADD CONSTRAINT customer_email_key UNIQUE (email);


--
-- Name: customer customer_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.customer
    ADD CONSTRAINT customer_pkey PRIMARY KEY (customer_id);


--
-- Name: dealer dealer_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.dealer
    ADD CONSTRAINT dealer_pkey PRIMARY KEY (dealer_id);


--
-- Name: employee employee_email_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.employee
    ADD CONSTRAINT employee_email_key UNIQUE (email);


--
-- Name: employee employee_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.employee
    ADD CONSTRAINT employee_pkey PRIMARY KEY (employee_id);


--
-- Name: invoice invoice_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.invoice
    ADD CONSTRAINT invoice_pkey PRIMARY KEY (invoice_id);


--
-- Name: payment payment_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_pkey PRIMARY KEY (payment_id);


--
-- Name: sale sale_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sale
    ADD CONSTRAINT sale_pkey PRIMARY KEY (sale_id);


--
-- Name: idx_car_status; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_car_status ON public.car USING btree (availability_status);


--
-- Name: idx_customer_license; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_customer_license ON public.customer USING btree (driver_license_number);


--
-- Name: sale before_car_sold; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER before_car_sold BEFORE INSERT ON public.sale FOR EACH ROW EXECUTE FUNCTION public.prevent_sale_if_unavailable();


--
-- Name: sale trg_mark_car_as_sold; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_mark_car_as_sold AFTER INSERT ON public.sale FOR EACH ROW EXECUTE FUNCTION public.mark_car_as_sold();


--
-- Name: invoice trg_set_due_date; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_set_due_date BEFORE INSERT ON public.invoice FOR EACH ROW EXECUTE FUNCTION public.set_default_due_date();


--
-- Name: User User_employee_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public."User"
    ADD CONSTRAINT "User_employee_id_fkey" FOREIGN KEY (employee_id) REFERENCES public.employee(employee_id);


--
-- Name: car car_brand_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.car
    ADD CONSTRAINT car_brand_id_fkey FOREIGN KEY (brand_id) REFERENCES public.carbrand(brand_id);


--
-- Name: car car_model_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.car
    ADD CONSTRAINT car_model_id_fkey FOREIGN KEY (model_id) REFERENCES public.carmodel(model_id);


--
-- Name: carmodel carmodel_brand_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.carmodel
    ADD CONSTRAINT carmodel_brand_id_fkey FOREIGN KEY (brand_id) REFERENCES public.carbrand(brand_id);


--
-- Name: employee employee_dealer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.employee
    ADD CONSTRAINT employee_dealer_id_fkey FOREIGN KEY (dealer_id) REFERENCES public.dealer(dealer_id);


--
-- Name: invoice invoice_sale_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.invoice
    ADD CONSTRAINT invoice_sale_id_fkey FOREIGN KEY (sale_id) REFERENCES public.sale(sale_id);


--
-- Name: payment payment_sale_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_sale_id_fkey FOREIGN KEY (sale_id) REFERENCES public.sale(sale_id);


--
-- Name: sale sale_customer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sale
    ADD CONSTRAINT sale_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES public.customer(customer_id);


--
-- Name: sale sale_employee_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sale
    ADD CONSTRAINT sale_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employee(employee_id);


--
-- Name: sale sale_reg_no_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sale
    ADD CONSTRAINT sale_reg_no_fkey FOREIGN KEY (reg_no) REFERENCES public.car(reg_no);


--
-- Name: TABLE customer; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE ON TABLE public.customer TO staff;


--
-- Name: COLUMN customer.name; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(name) ON TABLE public.customer TO staff;


--
-- Name: COLUMN customer.email; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(email) ON TABLE public.customer TO staff;


--
-- Name: COLUMN customer.phone; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(phone) ON TABLE public.customer TO staff;


--
-- Name: COLUMN employee.name; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(name) ON TABLE public.employee TO admin;


--
-- Name: COLUMN employee.address; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(address) ON TABLE public.employee TO admin;


--
-- Name: COLUMN employee.hire_date; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(hire_date) ON TABLE public.employee TO admin;


--
-- Name: COLUMN employee."position"; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT("position") ON TABLE public.employee TO admin;


--
-- Name: COLUMN employee.salary; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(salary) ON TABLE public.employee TO admin;


--
-- PostgreSQL database dump complete
--

