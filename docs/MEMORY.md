# Memory

One account bounds the memory that outlives a request. Its budget follows the computer's memory and how scarce it is. Over budget, memory is taken back from loaded disk files, then declaration tables, then idle programs.

| Cache | Bounded by |
| --- | --- |
| Loaded disk files | The account, and at most 24,000 file arenas |
| Declaration tables | The account |
| Resolved packages of idle programs | The account |
| Index | Charged to the account, never taken back |
| Problem board | Charged to the account, never taken back |
| Open documents and their trees | The open documents |
| Declarations remembered for redraws | The open documents |
| Semantic token results | The last 16 |
| Free arenas kept for reuse | A few in each pool; the file pool keeps at most four of up to 64 MiB each, less when memory is scarce |
| File listings, index bookkeeping, checker graph, settings | The size of the workspace |
| Disk watcher buffers on Windows | Two of 64 KiB for each workspace root and collection |
