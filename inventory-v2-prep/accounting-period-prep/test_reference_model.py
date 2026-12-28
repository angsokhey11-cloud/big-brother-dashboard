from datetime import date
from decimal import Decimal as D
import unittest
from reference_model import Balance, Event, PeriodPolicy, replay, revised_opening

JAN=date(2027,1,1)
DEC=date(2026,12,1)
FEB=date(2027,2,1)
MAR=date(2027,3,1)
BASE=Balance(D(100), D(370))
LATE=Event("dec-sale", date(2026,12,30), "sale", D(10), D(37))

class ContractTests(unittest.TestCase):
    def test_late_invoice(self):
        b, costs=revised_opening(BASE,JAN,[LATE,LATE])
        self.assertEqual(b,Balance(D(90),D(333)))
        self.assertEqual(costs,{"dec-sale":D(37)})
        self.assertEqual(BASE,Balance(D(100),D(370)))
    def test_later_purchase_sale_get_new_basis(self):
        events=[Event("buy",date(2027,1,2),"receipt",D(100),D(430)),Event("sale",date(2027,1,3),"sale",D(20))]
        old,_,oldcost=replay(BASE,JAN,events)
        new,_,newcost=replay(revised_opening(BASE,JAN,[LATE])[0],JAN,events)
        self.assertEqual(oldcost["sale"],D(80))
        self.assertEqual(newcost["sale"],D("80.315789"))
        self.assertEqual(new.value+D(37)+newcost["sale"],D(800))
        self.assertEqual(old.qty-new.qty,10)
        self.assertEqual(events[1].value,None)
    def test_multiple_months_and_transfer(self):
        events=[Event("batch",date(2027,1,2),"transfer",D(30)),Event("sale",date(2027,2,3),"sale",D(20)),Event("buy",date(2027,3,1),"receipt",D(9),D(36))]
        end,opens,cost=replay(revised_opening(BASE,JAN,[LATE])[0],JAN,events)
        self.assertEqual(opens[FEB],Balance(D(90),D(333)))
        self.assertEqual(opens[MAR],Balance(D(70),D(259)))
        self.assertEqual(end,Balance(D(79),D(295)))
        self.assertEqual(cost,{"sale":D(74)})
    def test_original_cost_return(self):
        end,opens,cost=replay(BASE,JAN,[Event("buy",date(2027,1,2),"receipt",D(100),D(430)),Event("return",date(2027,1,5),"return",D(10),original="dec-sale")],{"dec-sale":(D(10),D(37))})
        self.assertEqual(end,Balance(D(210),D(837)))
        self.assertEqual(cost["return"],D(-37))
        self.assertEqual(opens[JAN],BASE)
    def test_conflict_shortage_and_oversold_return(self):
        with self.assertRaises(ValueError):
            revised_opening(BASE,JAN,[LATE,Event("dec-sale",LATE.day,"sale",D(9),D(33))])
        with self.assertRaises(ValueError):
            replay(revised_opening(BASE,JAN,[LATE])[0],JAN,[Event("sale",JAN,"sale",D(95))])
        with self.assertRaises(ValueError):
            replay(BASE,JAN,[Event("return",JAN,"return",D(11),original="dec-sale")],{"dec-sale":(D(10),D(37))})
        with self.assertRaises(ValueError):
            revised_opening(BASE,JAN,[Event("unknown",LATE.day,"sale",D(10))])
    def test_period_permissions_and_cascade(self):
        p=PeriodPolicy(DEC)
        p.assert_open(LATE.day); p.assert_open(JAN)
        for admin,verified in [(False,True),(True,False)]:
            with self.assertRaises(ValueError):
                p.close(DEC,FEB,admin=admin,verified=verified)
        with self.assertRaises(ValueError):
            p.close(JAN,FEB,admin=True,verified=True)
        p.close(DEC,JAN,admin=True,verified=True)
        with self.assertRaises(ValueError): p.assert_open(LATE.day)
        p.assert_open(JAN)
        p.close(JAN,FEB,admin=True,verified=True)
        with self.assertRaises(ValueError): p.reopen(DEC,admin=True,reason="")
        p.reopen(DEC,admin=True,reason="Late invoice")
        p.assert_open(LATE.day); p.assert_open(JAN)
        self.assertEqual(len(p.audit),3)

if __name__=="__main__":
    unittest.main(verbosity=2)
