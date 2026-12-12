#!/bin/sh
#
# Show the miner's title bar and close button in the browser.
#

set -eu

# Openbox applies matching rules in order. Enable decorations for the miner
# after the base image's rule has maximized the window.
sed -i '/^[[:space:]]*<\/applications>[[:space:]]*$/i\
  <application type="normal" title="Twitch Drops Miner*">\
    <decor>yes</decor>\
  </application>
' /var/run/openbox/rc.xml
