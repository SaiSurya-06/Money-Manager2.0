> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# PremiumErrorWidget golden investigation

The expected screenshot was added in initial commit `9c5c745`. The golden test, image and widget are unchanged between Build 91 and accepted Build 92. The test constructs a standalone MaterialApp and compares a fixed error screen when run outside GitHub Actions. The established CI path still performs widget assertions.

## Evidence

| Standalone host probe | Different pixels | Interpretation |
| --- | ---: | --- |
| Build 91 and Build 92 in the existing test | 1,497 of 518,400 (0.29%) each | Predates the Build 92 change |
| Repeat Build 91 with Flutter 3.27.4 | 1,497 (0.29%) | Same PNG SHA-256 as the previous Build 91 host render, `5c99e91e388cfc15167683cccd8d9805f20d317825f8ba892facf16e60456130` |
| Scratch run forcing Material 2 | 86,273 (16.64%) | Switch does not reproduce the reference |
| Scratch run loading bundled Noto Sans for the absent Inter test font | 97,668 (18.84%) | Font substitution does not reproduce the reference |

Both PNGs are 540 × 960. The differing pixels stay within x=70–469 and y=474–651, around the error copy and controls. The same host output repeated byte for byte. The published reference is stale relative to the current pinned host render. The original renderer, defaults and fonts that produced the initial reference are unrecorded, so the precise historical environment contribution remains unverified. There is no evidence in this comparison of a new Build 92 UI defect.

No widget, tolerance, reference or CI condition changed. Keep the investigation open for a separate owner-reviewed visual baseline decision. Review both captures and agree on a reference environment before regenerating any expected image. This issue does not change functional acceptance.

[Expected reference](../../release-audit/error-screen-reference.png) · [Repeated host render](../../release-audit/error-screen-host.png) · [Isolated differences](../../release-audit/error-screen-diff.png) · [Tracker](https://github.com/SaiSurya-06/MoneyManager-App/issues/13)
