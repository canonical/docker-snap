#!/usr/bin/env bash
set -e

# A zero exit from nvidia-smi is not enough: a degenerate success with no GPU
# visible would still pass. Assert the output carries the real driver banner.
assert_driver() {
  echo "$1"
  echo "$1" | grep -q "Driver Version"
}

# Test nvidia-smi, in a container wherever the platform supports it.
smi_test() (
  # shellcheck disable=SC1091  # /etc/os-release is provided by the OS at runtime
  source /etc/os-release

  set -x

  case "$ID-$VERSION_ID" in
    ubuntu-24.04)
      smi_out=$(sudo docker run --rm --runtime=nvidia --gpus all --env PATH="${PATH}:/var/lib/snapd/hostfs/usr/bin" ubuntu nvidia-smi)
      assert_driver "$smi_out"
      ;;
    ubuntu-core-22)
      smi_out=$(sudo docker run --rm --runtime=nvidia --gpus all ubuntu bash -c "/snap/docker/*/graphics/bin/nvidia-smi")
      assert_driver "$smi_out"
      ;;
    ubuntu-core-24)
      # On the host first, from the kernel snap: the container path mounts the
      # same GPU stack, so a broken kernel component fails here with a clearer
      # cause than it would inside a container.
      smi_out=$(LD_LIBRARY_PATH=/var/snap/pc-kernel/common/kernel-gpu-2404/usr/lib/x86_64-linux-gnu/ /var/snap/pc-kernel/common/kernel-gpu-2404/usr/bin/nvidia-smi)
      assert_driver "$smi_out"
      # Then in a container, via the nvidia-smi the toolkit mounts from the
      # docker snap's gpu-2404 component.
      smi_out=$(sudo docker run --rm --runtime=nvidia --gpus all ubuntu bash -c "/snap/docker/*/gpu-2404*/usr/bin/nvidia-smi")
      assert_driver "$smi_out"
      ;;
    *)
      echo "Unsupported OS / version: $ID $VERSION_ID"
      exit 1
      ;;
  esac
)

# Test a vector addition sample workload
vector_add_test() (
  set -x
  sudo docker run --rm --runtime=nvidia --gpus all nvcr.io/nvidia/k8s/cuda-sample:vectoradd-cuda10.2
  sudo docker run --rm --runtime=nvidia --gpus all nvcr.io/nvidia/k8s/cuda-sample:vectoradd-cuda11.7.1
  sudo docker run --rm --runtime=nvidia --gpus all nvcr.io/nvidia/k8s/cuda-sample:vectoradd-cuda12.5.0
)

# Other flag combinations users reach for. Reported, not asserted, until we
# know which of them should work.
gpu_flags_probe() (
  local image=nvcr.io/nvidia/k8s/cuda-sample:vectoradd-cuda12.5.0
  local cases=(
    "--gpus all"
    "--gpus all --privileged"
    "--runtime=nvidia --gpus all --privileged"
    "--device nvidia.com/gpu=all"
  )
  local flags out rc result summary=""

  for flags in "${cases[@]}"; do
    echo "== docker run $flags"
    set +e
    # shellcheck disable=SC2086  # $flags is an intentional multi-arg split
    out=$(sudo docker run --rm $flags "$image" 2>&1)
    rc=$?
    set -e
    echo "$out"
    result=fail
    if [ "$rc" -eq 0 ] && grep -q "Test PASSED" <<<"$out"; then
      result=pass
    fi
    summary+="$(printf '%-42s %s (exit %s)' "$flags" "$result" "$rc")"$'\n'
  done

  echo "== gpu flags probe summary"
  printf '%s' "$summary"
)

print_logs() (
  set -x
  sudo snap logs -n 100 docker.nvidia-container-toolkit
)

print_logs

smi_test

vector_add_test

gpu_flags_probe
