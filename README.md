# Coffee App DevOps Pipeline

A CI/CD pipeline for a coffee ordering app, a small REST service with tests,
mocked data, and order tracking. GitHub Actions lints and tests every change, an Ansible
playbook configures the staging environment, and the app ships as a container through a
staged deployment strategy.

## Team

- Akshay Dongare

## Required pipeline elements

- [ ] GitHub Actions
- [ ] A linting step
- [ ] A testing step
- [ ] Secret management through GitHub
- [ ] An Ansible playbook to configure a staging / test environment
- [ ] Branch protection rules
- [ ] A release branch trigger
- [ ] A deployment strategy (canary releasing or "big flip")
- [ ] Deployment in a container

## License

Original work in this repository is under the [MIT License](LICENSE).
