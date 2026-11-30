const express = require('express');

const { requireToken } = require('../middleware/auth');
const files = require('../controllers/fileController');

const router = express.Router();

router.use(requireToken);
router.put('/:id', express.raw({ type: '*/*', limit: '5mb' }), files.put);
router.get('/:id', files.get);

module.exports = router;
