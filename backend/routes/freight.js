const express = require('express');
const router = express.Router();
const prisma = require('../db');

// ==============================
// FREIGHT BILL ENDPOINTS
// ==============================
router.get('/freight-bills', async (req, res) => {
  try {
    const bills = await prisma.freightBill.findMany({ orderBy: { id: 'desc' } });
    res.json(bills);
  } catch (error) {
    res.status(500).json({ error: 'Failed to fetch Freight Bills' });
  }
});

router.post('/freight-bills', async (req, res) => {
  try {
    const billData = { ...req.body };
    const reqBranch = (req.user && req.user.role !== 'admin')
      ? req.user.branch
      : (billData.branch || req.headers['x-branch-id'] || 'MAIN');
    billData.branch = reqBranch === 'ALL' ? 'MAIN' : reqBranch;
    
    if (billData.date) billData.date = new Date(billData.date);
    if (billData.grossFreight !== undefined && billData.grossFreight !== '') billData.grossFreight = parseFloat(billData.grossFreight);
    if (billData.advancePaid !== undefined && billData.advancePaid !== '') billData.advancePaid = parseFloat(billData.advancePaid);
    if (billData.commission !== undefined && billData.commission !== '') billData.commission = parseFloat(billData.commission);
    if (billData.shortage !== undefined && billData.shortage !== '') billData.shortage = parseFloat(billData.shortage);
    if (billData.tds !== undefined && billData.tds !== '') billData.tds = parseFloat(billData.tds);
    if (billData.netBalance !== undefined && billData.netBalance !== '') billData.netBalance = parseFloat(billData.netBalance);

    const bill = await prisma.freightBill.create({
      data: billData
    });
    res.status(201).json(bill);
  } catch (error) {
    console.error(error);
    if (error.code === 'P2002') {
      return res.status(400).json({ error: `Freight Bill Number ${req.body.billNumber || ''} already exists.` });
    }
    res.status(500).json({ error: 'Failed to create Freight Bill' });
  }
});

module.exports = router;
