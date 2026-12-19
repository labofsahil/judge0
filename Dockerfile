FROM judge0/compilers:1.4.0 AS production

ENV JUDGE0_HOMEPAGE "https://judge0.com"
LABEL homepage=$JUDGE0_HOMEPAGE

ENV JUDGE0_SOURCE_CODE "https://github.com/judge0/judge0"
LABEL source_code=$JUDGE0_SOURCE_CODE

ENV JUDGE0_MAINTAINER "Herman Zvonimir Došilović <hermanz.dosilovic@gmail.com>"
LABEL maintainer=$JUDGE0_MAINTAINER

ENV RUBY_VERSION "3.4.13"
ENV RUBY_SHA256 "d0d3bf3dd8c224a3c3b7ecd816a0f1b2cbcf4f87b5afcbdbe91d3fef177f351a"
ENV RUSTUP_VERSION "1.29.4"
ENV RUST_TOOLCHAIN "1.100.1"
ENV RUSTUP_SHA256_X86_64 "dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13"
ENV RUSTUP_SHA256_AARCH64 "62688ed6e38d7331725d3d7d6029811188350be85d74f07f6edf22929a8a9125"
ENV GEM_HOME "/opt/.gem/"

# Install Ruby 3.4.13 with YJIT into /usr/local/ruby-3.4.13 while preserving
# /usr/local/ruby-2.7.0 from judge0/compilers:1.4.0 for language id 72.
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      build-essential \
      ca-certificates \
      cron \
      curl \
      libffi-dev \
      libgmp-dev \
      libpq-dev \
      libreadline-dev \
      libssl-dev \
      libyaml-dev \
      sudo \
      zlib1g-dev && \
    case "$(uname -m)" in \
      x86_64) RUSTUP_ARCH="x86_64-unknown-linux-gnu"; RUSTUP_SHA256="${RUSTUP_SHA256_X86_64}" ;; \
      aarch64|arm64) RUSTUP_ARCH="aarch64-unknown-linux-gnu"; RUSTUP_SHA256="${RUSTUP_SHA256_AARCH64}" ;; \
      *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;; \
    esac && \
    curl --proto '=https' --tlsv1.2 -fsSL "https://static.rust-lang.org/rustup/archive/${RUSTUP_VERSION}/${RUSTUP_ARCH}/rustup-init" -o /tmp/rustup-init && \
    echo "${RUSTUP_SHA256}  /tmp/rustup-init" | sha256sum -c - && \
    chmod +x /tmp/rustup-init && \
    /tmp/rustup-init -y --no-modify-path --profile minimal --default-toolchain "${RUST_TOOLCHAIN}" && \
    rm -f /tmp/rustup-init && \
    export PATH="/root/.cargo/bin:$PATH" && \
    curl -fsSL "https://cache.ruby-lang.org/pub/ruby/3.4/ruby-${RUBY_VERSION}.tar.gz" -o /tmp/ruby.tar.gz && \
    echo "${RUBY_SHA256}  /tmp/ruby.tar.gz" | sha256sum -c - && \
    mkdir -p /usr/src/ruby && \
    tar -xzf /tmp/ruby.tar.gz -C /usr/src/ruby --strip-components=1 && \
    rm /tmp/ruby.tar.gz && \
    cd /usr/src/ruby && \
    ./configure \
      --prefix="/usr/local/ruby-${RUBY_VERSION}" \
      --disable-install-doc \
      --enable-shared \
      --enable-yjit && \
    make -j"$(nproc)" && \
    make install && \
    cd / && \
    rm -rf /usr/src/ruby /root/.rustup /root/.cargo && \
    rm -rf /var/lib/apt/lists/* && \
    echo "gem: --no-document" > /root/.gemrc && \
    npm install -g --unsafe-perm aglio@2.3.0

ENV PATH "/usr/local/ruby-${RUBY_VERSION}/bin:/opt/.gem/bin:$PATH"
ENV RUBY_YJIT_ENABLE "1"

RUN gem install bundler:2.6.7

EXPOSE 2358

WORKDIR /api

COPY Gemfile* ./
RUN RAILS_ENV=production bundle

COPY cron /etc/cron.d
RUN cat /etc/cron.d/* | crontab -

COPY . .

ENTRYPOINT ["/api/docker-entrypoint.sh"]
CMD ["/api/scripts/server"]

RUN useradd -u 1000 -m -r judge0 && \
    echo "judge0 ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers && \
    chown judge0: /api/tmp/

USER judge0

ENV JUDGE0_VERSION "1.13.1"
LABEL version=$JUDGE0_VERSION


FROM production AS development

CMD ["sleep", "infinity"]
