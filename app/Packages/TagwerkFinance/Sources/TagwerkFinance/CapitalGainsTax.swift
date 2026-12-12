import Foundation

/// Values of the simplified capital gains tax deduction (specification 8.10). All three can be changed by the user.
public struct CapitalGainsTaxSettings: Sendable, Hashable, Codable {
    /// Flat tax including the solidarity surcharge, as a fraction (0.26375).
    public var rate: Decimal
    /// Saver's allowance that is still unused, in euros.
    public var allowance: Decimal
    /// Partial exemption as a fraction (0, 0.15 or 0.30).
    public var partialExemption: Decimal

    public init(rate: Decimal, allowance: Decimal, partialExemption: Decimal) {
        self.rate = rate
        self.allowance = allowance
        self.partialExemption = partialExemption
    }

    /// Start values for single assessment without church tax, legal status 2026.
    /// Checked against the wording of the statutes on 12 December 2026 (gesetze-im-internet.de):
    /// - flat tax of 25 %: § 32d Abs. 1 Satz 1 EStG
    /// - solidarity surcharge of 5.5 % of the withholding tax, without an exemption limit for that tax:
    ///   § 3 Abs. 1 Nr. 5, § 3 Abs. 3, § 4 Satz 1 SolZG 1995; 25 % x 1.055 = 26.375 %
    /// - saver's allowance of 1,000 euros (2,000 euros for spouses assessed jointly): § 20 Abs. 9 EStG
    /// - partial exemption of 30 % for equity funds (15 % for mixed funds, half of it): § 20 Abs. 1 Satz 1, Abs. 2 InvStG 2018
    public static let germany2026 = CapitalGainsTaxSettings(rate: decimalLiteral("0.26375"), allowance: 1_000,
                                                            partialExemption: decimalLiteral("0.30"))

    /// The steps offered for the partial exemption: none, mixed funds, equity funds. Real estate funds (60 % and 80 %) are not offered.
    public static let partialExemptionSteps: [Decimal] = [0, decimalLiteral("0.15"), decimalLiteral("0.30")]
}

public enum CapitalGainsTax {
    /// Tax = max(0, G (1 - TF) - F) x s. Losses and gains below the allowance are tax free.
    public static func tax(gain: Decimal, settings: CapitalGainsTaxSettings) -> Money {
        let taxable = gain * (1 - settings.partialExemption) - settings.allowance
        guard taxable > 0 else { return .zero }
        return Money(rounding: taxable * settings.rate)
    }
}
