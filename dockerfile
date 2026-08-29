# استفاده از تصویر پایه Python 3.12 (سبک و سریع)
FROM python:3.12-slim

# تنظیم working directory داخل container
WORKDIR /app

# کپی کردن فایل requirements.txt اول (برای استفاده از کش لایه‌ها)
COPY requirements.txt .

# نصب وابستگی‌ها
RUN pip install --no-cache-dir -r requirements.txt

# کپی کردن تمام کدهای پروژه به container
COPY . .

# پورت 5005 رو برای خارج از container باز میکنیم
EXPOSE 5005

# دستور اجرای برنامه
CMD ["python3", "app.py"]
