ARG BASE_IMAGE=twitchdropsminer-web:latest
FROM ${BASE_IMAGE}

# Restrict APT trust to Google's active signing key for this source.
ADD --chmod=0644 https://dl.google.com/linux/linux_signing_key.pub /etc/apt/keyrings/google-chrome.asc
RUN printf '%s\n' \
        'Types: deb' \
        'URIs: https://dl.google.com/linux/chrome/deb/' \
        'Suites: stable' \
        'Components: main' \
        'Signed-By: /etc/apt/keyrings/google-chrome.asc EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796' \
        > /etc/apt/sources.list.d/chrome-test.sources && \
    apt-get update && \
    apt-get install -y --no-install-recommends google-chrome-stable && \
    rm -f /etc/apt/sources.list.d/chrome-test.sources \
        /etc/apt/sources.list.d/google-chrome.list && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

# Zendriver selects the shortest detected executable path.
COPY --chmod=0755 chrome.sh /usr/bin/chrome
RUN /usr/bin/chrome --version
