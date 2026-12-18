# First release review · 0.1.0

Reviewed the whole tree at e8980e7, including routing, discovery, AppKit, packaging, fixtures and history.

- Focus loss during a meeting launch, another handoff or a queue transition: fixed. The AppKit check exercises focus loss, a numbered choice, a queued link and outside dismissal.
- Two deliberate cancellations retain only the latest one: intentional. Section 7.1 provides one recent cancellation, not a history.
- Unknown Slack team in a direct client link: fixed. Both Slack URL forms require a known workspace before native handoff.
- First-run fallback: fixed. Prefer the saved browser, then the current HTTPS handler when available.
- Case-sensitive running-app lookup: fixed by canonicalizing configured Chromium IDs. No evidence that a missing launch date alone proves an existing instance. Unconditionally repeating the handoff could open a second tab.
- Empty or path-like profile and impossible host patterns: rejected during validation.
- Failed browser names, repeated failed choices and routine rewrite misses in alerts: fixed. Discarded schemes no longer clear the reopen slot.
- Signing errors and broad process matching: fixed. Installation stages and verifies a replacement and restores the previous copy if launch fails.
- Distribution: source release with local signing. No prebuilt download. Added icon, demo, install instructions, CLI help and version.
- Privacy: the scanner flagged a synthetic Chrome fixture. Its encoded placeholder explicitly identifies itself as fake. Checked the history against the private denylist and inspected URL test cases separately.

The real meeting recorder, the launch-date race, login items and notification permissions were not exercised during this review.
