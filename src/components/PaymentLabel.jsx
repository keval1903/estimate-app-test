// A payment on the statement: the method (Cash, UPI...) in green, reference and remark in black.
import { paymentLabelParts } from '../lib/paymentLabel'

export const FINAL_TOTAL_COLOR = '#fde047' // yellow behind the last Total of a sheet

export default function PaymentLabel({ payment }) {
  const { method, rest } = paymentLabelParts(payment)
  return <>{method && <span style={{ color: '#15803d', fontWeight: 700 }}>{method}</span>}{rest}</>
}
