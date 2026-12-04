"""Authorization unit tests: no Supabase connection required."""
import os
import sys
import types
import unittest
from pathlib import Path
try:
    import psycopg
except ModuleNotFoundError:
    psycopg=types.ModuleType('psycopg')
    rows=types.ModuleType('psycopg.rows')
    rows.dict_row=object()
    sys.modules['psycopg']=psycopg
    sys.modules['psycopg.rows']=rows
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from app.security import access_for_identity

class AccessTests(unittest.TestCase):
    def test_admin_permissions(self):
        u={'username':'admin','role':'admin','entities':[]}
        self.assertTrue(access_for_identity(u,'509004',True))
        self.assertTrue(access_for_identity(u,'509000',False))
        self.assertFalse(access_for_identity(u,'509000',True))
        self.assertFalse(access_for_identity(u,'509051',False))
        self.assertFalse(access_for_identity(u,'50901a',False))

    def test_accountant_permissions(self):
        u={'username':'accountant','role':'accountant','entities':['509004']}
        self.assertTrue(access_for_identity(u,'509004',True))
        self.assertFalse(access_for_identity(u,'509005',False))
        self.assertFalse(access_for_identity(u,'509000',False))

    def test_viewer_permissions(self):
        u={'username':'viewer','role':'viewer','entities':['509004']}
        self.assertTrue(access_for_identity(u,'509004',False))
        self.assertFalse(access_for_identity(u,'509004',True))

    def test_corporate_scope(self):
        u={'username':'corporate','role':'accountant','entities':['992580']}
        self.assertTrue(access_for_identity(u,'509024',False))
        self.assertTrue(access_for_identity(u,'509024',True))
        self.assertTrue(access_for_identity(u,'509000',False))
        self.assertFalse(access_for_identity(u,'509000',True))

    def test_no_identity(self):
        self.assertFalse(access_for_identity(None,'509004'))
        self.assertFalse(access_for_identity({'role':'guest','entities':['509004']},'509004'))

if __name__=='__main__':unittest.main()
