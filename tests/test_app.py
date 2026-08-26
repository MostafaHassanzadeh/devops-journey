import sys
import os

# اضافه کردن مسیر پروژه به sys.path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

def test_import():
    """تست اینکه آیا app.py بدون خطا import میشه"""
    try:
        import app
        assert hasattr(app, 'app')
        print("✅ Import test passed!")
    except Exception as e:
        print(f"❌ Import test failed: {e}")
        raise

def test_app_exists():
    """تست اینکه آیا app وجود داره"""
    import app
    assert app.app is not None
    print("✅ App test passed!")
