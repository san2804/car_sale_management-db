📌 Project Overview

This project is a relational database system built in PostgreSQL for managing a car dealership’s operations. It simulates real-world workflows such as car sales, test drives, customer management, employee records, invoicing, and payments, while enforcing data integrity and business rules through triggers, functions, and role-based access control.

The project demonstrates core database engineering skills:

Database schema design & normalization

Constraints, relationships, and indexing

PL/pgSQL functions, triggers, and stored procedures

Transaction handling (commit/rollback)

Role-based security & access control

🗄️ Database Schema

The database includes the following main entities:

User – system users linked to employees (with role & login details)

Car, CarBrand, CarModel – car details and specifications

Customer – customers with contact and license information

Dealer – dealerships selling cars

Employee – dealership staff

Sale – completed car sales

Invoice – invoices generated for sales & test drives

Payment – payment records

Relationships:

Each Sale links to a Car, Customer, and Employee.

Each Invoice and Payment link to a Sale.

Cars link to CarBrand and CarModel.

⚙️ Key Features
🔹 Functions & Stored Procedures

calculate_total_sale_amount() – Computes total price after discounts & taxes.

get_available_cars_count() – Returns count of available cars.

process_car_sale() – Handles full car sale workflow (validation → sale record → payment → invoice).

log_test_drive() – Logs customer test drives as zero-amount invoices/payments.

register_and_test_drive() – Registers a new customer and schedules a test drive.

🔹 Triggers

prevent_sale_if_unavailable – Blocks sales of cars not marked "Available".

mark_car_as_sold – Updates car status to "Sold" after a sale.

set_default_due_date – Automatically sets invoice due date = issue date + 15 days.

🔹 Security & Roles

staff role: Can view customer details & update records.

admin role: Can view employee details including salary.

📌 Skills Demonstrated

Database Design: Normalized schema, constraints, PK/FK relationships.

Procedural SQL: PL/pgSQL functions, procedures, triggers.

Transactions: Commit/rollback handling inside procedures.

Optimization: Indexes on frequently queried columns.

Security: Role-based access control using GRANT.

📈 Future Improvements

Add sample analytics queries (e.g., sales trends by brand, top employees).

Build a REST API or simple UI (Python/Node/Java) to interact with the DB.

Implement unit tests for stored procedures.

Add data migration/ETL pipeline for reporting.

📜 License

This project is released under the MIT License – feel free to use and adapt it.

✨ With this project, I’ve demonstrated database engineering fundamentals in PostgreSQL, including schema design, integrity enforcement, procedural SQL, and security best practices.
