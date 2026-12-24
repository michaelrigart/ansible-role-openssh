ARG BASE
FROM ${BASE}
RUN apt-get update \
  && apt-get install -y --no-install-recommends python3 python3-apt sudo systemd systemd-sysv \
  && rm -f /usr/sbin/policy-rc.d
CMD ["/sbin/init"]
