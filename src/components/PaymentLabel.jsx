// A payment on the statement: the method (Cash, UPI...) in green, reference and remark in black.
import { paymentLabelParts } from '../lib/paymentLabel'

// Yellow marks the final amount of a sheet: "Total outstanding" for clients with GST, otherwise the
// last Total. With GST, that last Total is light orange so the two are easy to tell apart.
export const FINAL_COLOR = '#fde047'
export const lastTotalColor = hasGst => hasGst ? '#fed7aa' : FINAL_COLOR

export default function PaymentLabel({ payment }) {
  const { method, rest } = paymentLabelParts(payment)
  return <>{method && <span style={{ color: '#15803d', fontWeight: 700 }}>{method}</span>}{rest}</>
}
