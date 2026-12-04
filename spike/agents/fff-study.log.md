# fff study: log

## Status
- Done: full read of fff (1-1145); sections 1-6 written to fff-study.md; 4 probes run
- In progress: none
- Next: handback
- Discarded hypotheses: none

## Log (append-only)

- [17:15] read fff 1-1145 in full (Read tool). greps: trap, stty, 2026, mouse, printf -v, subshells, checkwinsize. README grep for bash/mouse/resize.

- [17:16] tests run: SIGINT->EXIT trap (rc=124, trap fired); lone ESC with -t 0.05 (rc=142); \e[1;5C leak (REPLY=[1, next=;); LC_ALL=C read -n1 on é gives byte. Results file written.
