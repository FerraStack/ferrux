# SPDX-License-Identifier: Apache-2.0
# Scrollback seed typed into the terminal by the CI screenshot job (POSIX sh/mksh):
# 300 numbered lines, so the job can tell whether history survives HOME, relaunch and rotation.
i=1
while [ "$i" -le 300 ]; do
  echo "KEEPVIEW-$i"
  i=$((i + 1))
done
echo KEEPVIEW-DONE
