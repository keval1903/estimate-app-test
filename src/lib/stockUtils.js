import { supabase } from './supabase'
import { fetchAll, chunks } from './fetchAll.js'

// Load exactly the products used by the given items, keyed by id.
// (Loading the whole products table returns at most 1000 rows in no fixed order,
// so some products were randomly missing and their stock was silently skipped.)
export async function fetchProductMap(items) {
  const ids = [...new Set((items || []).map(it => it.product_id).filter(Boolean))]
  const prodMap = {}
  for (let i = 0; i < ids.length; i += 200) {
    const { data, error } = await supabase.from('products').select('*').in('id', ids.slice(i, i + 200))
    if (error) throw error
    for (const p of (data || [])) prodMap[p.id] = p
  }
  return prodMap
}

export async function restoreStockForEstimates(estIds) {
  if (!estIds || estIds.length === 0) return;
  
  try {
    // Every item of every bill, or the stock of the rest would silently not be restored.
    const items = [];
    for (const ids of chunks(estIds)) {
      items.push(...await fetchAll(() => supabase
        .from('estimate_items')
        .select('*, estimates(bill_number, site_name, type, platform)')
        .in('estimate_id', ids)
        .order('id')));
    }

    if (items.length === 0) return;

    const prodMap = await fetchProductMap(items);

    for (const it of items) {
      if (it.product_id && prodMap[it.product_id] && prodMap[it.product_id].has_stock) {
        const qty = (it.calculation_type_snapshot === 'SQFT' || it.calculation_type_snapshot === 'INCH' || it.calculation_type_snapshot === 'FEET') ? (parseFloat(it.nos) || 0) : (parseFloat(it.quantity) || 0);
        
        if (qty > 0) {
          const type = it.estimates?.type;
          if (type === 'ESTIMATE' || type === 'RETURN') {
            const p = prodMap[it.product_id];
            const isReturn = type === 'RETURN';
            const stockDelta = isReturn ? -qty : qty; // Returning a return means deducting stock
            const newStock = Number(p.stock) + stockDelta;
            
            await supabase.from('products').update({ stock: newStock }).eq('id', p.id);
            prodMap[it.product_id].stock = newStock; // Update local map for subsequent items
            
            await supabase.from('stock_history').insert({
              product_id: p.id,
              change_type: 'ESTIMATE_DELETED_RESTORE',
              quantity_changed: stockDelta,
              estimate_id: it.estimate_id,
              bill_number: it.estimates?.bill_number?.toString(),
              site_name: it.estimates?.site_name,
              platform: it.estimates?.platform
            });
          }
        }
      }
    }
  } catch (error) {
    console.error("Failed to restore stock for deleted estimates:", error);
  }
}
