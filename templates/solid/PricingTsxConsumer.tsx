// TypeScript JSX consumer proving strict type compatibility with generated pricing.d.ts
import type { PricingBridge } from "../../src/bridge/pricing.js";

export function PricingTsxConsumer(props: { bridge: PricingBridge; seats: number; unitCents: number }) {
  const total = props.bridge.totalCents(props.seats, props.unitCents);
  const discount = props.bridge.discountCents(props.seats, props.unitCents);
  return (
    <output data-testid="tsx-pricing-summary">
      {total} cents (saved {discount})
    </output>
  );
}
