## Windows 0.1.2

- Park stationary reduced-motion and pinned-vitals timing between actual deadlines instead of waking repeatedly, preserving the existing action sequence, input wake, repaint, and sensor cadence.
- On the standard Windows 2022 x64 hosted machine, with a pinned vitals card, reduced-motion preference and 20 real owned clicks per 60 seconds, two matched orderings reduced process CPU time by 26.3% and 19.99%; median working set by 1.17% and 1.60%. These scoped results exceeded observed A/A drift. The same native fixture reduced quiet card callbacks 116 to 19 and autoplay callbacks 22 to 6, with 10 samples and paints unchanged.
- No general idle CPU-time, private-memory, full-motion performance or 20%-RAM claim. Mac preview and its update channel are unchanged.

Install via the Windows ZIP; existing installed copies use the same original signed update channel. Recovery remains available via recover.cmd.
