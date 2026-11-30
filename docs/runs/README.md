# Workflow run records

GitHub keeps a workflow run, and its log, with the repository that ran it, so the runs of this
pipeline stayed with the private repository where it was built. These pages record the 65 runs
that the reports, issues and pull requests name, and the links in those texts point here.

A script built each page from the run's own data, saved from GitHub's API before the logs
expired: the event, the commit, the times, each job and step with its result, and the lines that
the pipeline printed. The pages leave out the runner's own boilerplate, such as the checkout and
the echo of each step's script. The quoted lines use this repository's names for hosts, users and
paths, and they leave out Discord message ids. The app was rewritten for this public version, so
the pages give the app's test totals but not the names of its tests.

## Canary release

- [Run 2](40038475088.md), 2026-10-23, failure: stand-in 2.0.0 rolled back on production
- [Run 3](40038941498.md), 2026-10-23, success: stand-in 2.0.1 promoted on production
- [Run 8](40050988092.md), 2026-10-24, failure: stand-in 2.3.0 rolled back on production
- [Run 9](40106659742.md), 2026-10-24, success: stand-in 0.0.1 deployed on production as the only track, tagged v0.0.1
- [Run 10](40126513701.md), 2026-10-24, success: stand-in 0.0.2 promoted on production, tagged v0.0.2
- [Run 11](40127729713.md), 2026-10-24, success: stand-in 0.0.2 deployed on staging as the only track
- [Run 13](40217346113.md), 2026-10-25, success: stand-in 0.0.3 promoted on production, tagged v0.0.3
- [Run 15](40221775518.md), 2026-10-25, failure: stand-in 0.0.6 rolled back on production
- [Run 17](40622220349.md), 2026-10-28, success: 0.1.0 deployed on production as the only track, tagged v0.1.0
- [Run 18](40623031097.md), 2026-10-28, failure: 0.1.1 rolled back on production
- [Run 19](40626006711.md), 2026-10-28, success: 0.1.2 promoted on production, tagged v0.1.2
- [Run 23](46201595195.md), 2026-11-28, success: 0.1.3 promoted on production, tagged v0.1.3
- [Run 24](46203521136.md), 2026-11-28, failure: 0.1.4 rolled back on production
- [Run 25](46205540536.md), 2026-11-29, success: 0.1.5 promoted on production, tagged v0.1.5

## Release

- [Run 1](40026784852.md), 2026-10-23, failure: Resolve version failed before its first step
- [Run 2](40026787583.md), 2026-10-23, failure: Resolve version failed before its first step
- [Run 3](40033947669.md), 2026-10-23, success: dry run of 0.1.0
- [Run 4](40033950223.md), 2026-10-23, failure: refused: version '1.2' is not MAJOR.MINOR.PATCH
- [Run 6](40106451317.md), 2026-10-24, success: opened pull request #87 for 0.0.1
- [Run 7](40126052520.md), 2026-10-24, failure: 0.0.2 stopped: release/0.0.2 does not contain main, and release branches take only pull requests
- [Run 8](40126360761.md), 2026-10-24, success: opened pull request #91 for 0.0.2
- [Run 10](40216777114.md), 2026-10-25, success: stand-in 0.0.3 passed staging and opened pull request #104
- [Run 12](40218306442.md), 2026-10-25, failure: stand-in 0.0.4 failed on staging in Load-test staging with k6
- [Run 14](40219114383.md), 2026-10-25, success: stand-in 0.0.5 passed staging and opened pull request #107
- [Run 16](40221362498.md), 2026-10-25, success: stand-in 0.0.6 passed staging and opened pull request #108
- [Run 17](40222298797.md), 2026-10-25, success: stand-in 0.0.7 passed staging and opened pull request #109
- [Run 18](40618435326.md), 2026-10-28, success: 0.1.0 passed staging and opened pull request #121
- [Run 19](40622619721.md), 2026-10-28, success: 0.1.1 passed staging and opened pull request #122
- [Run 20](40624571277.md), 2026-10-28, success: 0.1.2 passed staging and opened pull request #123
- [Run 21](46191981452.md), 2026-11-28, success: 0.1.3 passed staging and opened pull request #165
- [Run 22](46203096098.md), 2026-11-28, success: 0.1.4 passed staging and opened pull request #166
- [Run 23](46204752171.md), 2026-11-29, success: 0.1.5 passed staging and opened pull request #167
- [Run 24](46214578771.md), 2026-11-29, success: 0.1.6 passed staging and opened pull request #170

## CI

- [Run 1](40034291617.md), 2026-10-23, failure: pull request #54, Test failed in Canary routing (1 failing case)
- [Run 43](40106451306.md), 2026-10-24, success: push to release/0.0.1, Lint and Test passed
- [Run 44](40106532390.md), 2026-10-24, failure: pull request #87, no jobs
- [Run 48](40126207799.md), 2026-10-24, success: pull request #90, Lint and Test passed
- [Run 49](40126360747.md), 2026-10-24, success: push to release/0.0.2, Lint and Test passed
- [Run 50](40126393625.md), 2026-10-24, failure: pull request #91, no jobs
- [Run 55](40127580514.md), 2026-10-24, success: push to dev, Lint and Test passed
- [Run 59](40210900529.md), 2026-10-25, success: pull request #99, Lint and Test passed
- [Run 67](40215837972.md), 2026-10-25, failure: pull request #98, Test failed in k6 traffic (1 failing case)
- [Run 69](40216492156.md), 2026-10-25, success: push to dev, Lint and Test passed
- [Run 70](40216500936.md), 2026-10-25, success: pull request #98, Lint and Test passed
- [Run 71](40216730930.md), 2026-10-25, success: push to dev, Lint and Test passed
- [Run 72](40216777158.md), 2026-10-25, success: push to release/0.0.3, Lint and Test passed
- [Run 73](40216930874.md), 2026-10-25, failure: pull request #104, no jobs
- [Run 80](40577188615.md), 2026-10-27, success: pull request #110, Lint and Test passed
- [Run 82](40583419081.md), 2026-10-27, success: pull request #112, Lint and Test passed
- [Run 84](40586413979.md), 2026-10-27, success: pull request #113, Lint and Test passed
- [Run 86](40589392493.md), 2026-10-27, success: pull request #115, Lint and Test passed
- [Run 88](40591118724.md), 2026-10-27, success: pull request #116, Lint and Test passed
- [Run 90](40593655203.md), 2026-10-27, success: pull request #117, Lint, Test and Build passed
- [Run 92](40598640852.md), 2026-10-27, success: pull request #119, Lint, Test and Build passed
- [Run 107](41376415442.md), 2026-11-02, failure: pull request #128, Lint failed in Lint Ansible
- [Run 165](46093673131.md), 2026-11-28, success: pull request #162, Test failed in Canary routing (2 failing cases), then Test and Build passed on the second attempt
- [Run 171](46188173064.md), 2026-11-28, success: pull request #164, Lint, Test and Build passed

## Monitoring stack

- [Run 2](40037555936.md), 2026-10-23, success: deployed to staging and production
- [Run 3](40039320664.md), 2026-10-23, success: deployed to staging and production
- [Run 4](40040024306.md), 2026-10-23, success: deployed to staging and production

## Dependabot updates

- [Run 3](40127588944.md), 2026-10-24, failure: Docker images in `/.github/lint` and `/tests/standin`, failed with dependency_file_not_supported
- [Run 7](40579683883.md), 2026-10-27, failure: Docker images in `/.github/lint` and `/tests/standin`, failed with dependency_file_not_supported
- [Run 19](41155828477.md), 2026-10-31, failure: Docker images in `/.github/lint` and `/tests/standin`, failed with dependency_file_not_supported
- [Run 24](41376337757.md), 2026-11-02, success: Docker images in `/scripts/ci/lint` and `/tests/standin`, opened a pull request
- [Run 30](41379960300.md), 2026-11-02, success: Docker images in `/scripts/ci/lint` and `/tests/standin`, opened a pull request
