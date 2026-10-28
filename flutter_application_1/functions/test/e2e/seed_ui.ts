// Seeds the emulators for tool/responsive_audit.js (not part of the e2e suite). Emulator only.
import { admin, ATs, createUser } from './harness';

async function main() {
  await createUser('admin', 'admin', 'Ana Admin');
  await createUser('staff', 'staff', 'Sam Staff');
  await admin.doc('users/staff').update({ staffRole: 'Staff (all)' });
  await createUser('cust', 'customer', 'Carla Customer With A Very Long Name');
  await admin.collection('inventory').doc('gal').set({ name: '5-Gallon Container', available: 120, outInUse: 30, total: 150, price: 250 });
  await admin.doc('config/pricing').set({ refillPrice: 30, newGallonPrice: 250 });
  const statuses = ['Pending', 'Preparing', 'Out for Delivery', 'Delivered', 'Picked Up', 'Cancelled'];
  const b = admin.batch();
  for (let i = 0; i < 35; i++) {
    const st = statuses[i % statuses.length];
    b.set(admin.collection('orders').doc(`ord-ui-${String(i).padStart(2, '0')}`), {
      customerId: i % 3 === 0 ? 'cust' : `walkin${i}`,
      customerName: i % 3 === 0 ? 'Carla Customer With A Very Long Name' : `Walk-in Customer ${i}`,
      customerContact: '+63917123' + String(4000 + i), address: `${i} Rizal Avenue Extension, Barangay San Isidro, Makati City`,
      quantity: 1 + (i % 4), amount: 30 * (1 + (i % 4)), orderCategory: i % 2 ? 'Refill' : 'New Gallon',
      type: i % 2 ? 'Delivery' : 'Pick-up', paymentMethod: i % 4 ? 'Cash' : 'GCash',
      paymentStatus: ['Delivered', 'Picked Up'].includes(st) && i % 2 ? 'Paid' : 'Unpaid',
      amountPaid: ['Delivered', 'Picked Up'].includes(st) && i % 2 ? 30 * (1 + (i % 4)) : 0,
      status: st, notes: '', isHistorical: false, inventoryItemName: '5-Gallon Container',
      createdAt: ATs.fromMillis(Date.now() - i * 3600_000),
    });
  }
  for (let i = 0; i < 14; i++) {
    b.set(admin.collection('gallons').doc(`GAL-UI${String(i).padStart(4, '0')}-01`), {
      customerId: 'cust', customerName: 'Carla Customer With A Very Long Name', status: i % 5 ? 'With Customer' : 'At Station',
      condition: 'Good', fillCount: i, createdAt: ATs.now(), lastFilledAt: ATs.now(),
    });
  }
  for (let i = 0; i < 8; i++) {
    b.set(admin.collection('expenses').doc(`exp-${i}`), {
      category: 'Utilities', description: `Electric bill and miscellaneous supplies ${i}`, amount: 500 + i * 37,
      date: ATs.fromMillis(Date.now() - i * 86400_000), createdAt: ATs.now(), createdBy: 'admin',
    });
  }
  await b.commit();
  console.log('seeded');
}
main().then(() => process.exit(0), (e) => { console.error(e); process.exit(1); });
