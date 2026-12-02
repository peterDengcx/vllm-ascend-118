#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 8 ]]; then
  echo "Usage: $0 DEVICE_IDS PORT DP_SIZE DP_RANK DP_ADDRESS DP_RPC_PORT TP_SIZE PCP_SIZE" >&2
  exit 2
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

set +u
source /usr/local/Ascend/ascend-toolkit/set_env.sh
source /usr/local/Ascend/cann-9.3.0/share/info/ascendnpu-ir/bin/set_env.sh
source /usr/local/Ascend/nnal/atb/set_env.sh --cxx_abi=1
set -u
export VLLM_SERVER_DEV_MODE=1
export ASCEND_GLOBAL_RESOURCE_CONFIG='{"comm_resource_config.link_priority":"PEER2PEER"}'
export ASCEND_LOCAL_COMM_RES='{"version":"1.3"}'
export NO_PROXY='*'
export no_proxy='*'
export HCCL_IF_BASE_PORT=$((51600 + $4 * 100))

export PYTHONPATH="/experiment/hy4-decode-cpu-wait-20261202-run02/candidate-run01/scripts:/experiment/hy4-decode-cpu-wait-20261202-run02/candidate-run01/scripts:/experiment/hy4-decode-cpu-wait-20261202-run02/vllm:/experiment/hy4-decode-cpu-wait-20261202-run02/candidate-run01/source${PYTHONPATH:+:$PYTHONPATH}"
export ASCEND_RT_VISIBLE_DEVICES=0,1,2,3
export VLLM_HOST_IP=127.0.0.1
export HCCL_BUFFSIZE=1024
export PYTORCH_NPU_ALLOC_CONF=expandable_segments:True
export VLLM_LOGGING_LEVEL=INFO
export VLLM_USE_V2_MODEL_RUNNER=1

exec /usr/local/python3.12.13/bin/python /experiment/hy4-decode-cpu-wait-20261202-run02/candidate-run01/bin/vllm serve /data/models/HY4-Flash-W4A8 \
  --host 127.0.0.1 --port "$2" \
  --tensor-parallel-size "$7" --prefill-context-parallel-size "$8" \
  --data-parallel-size "$3" --data-parallel-size-local 1 \
  --data-parallel-external-lb --data-parallel-rank "$4" \
  --data-parallel-address "$5" --api-server-count 1 --device-ids "$1" \
  --data-parallel-rpc-port "$6" \
  --served-model-name hy4-flash \
  --dtype bfloat16 \
  --quantization ascend \
  --engram-config '{"cpu_offload":true,"dp_shared_memory":true}' \
  --max-num-seqs 128 \
  --max-model-len 262144 \
  --max-num-batched-tokens 4096 \
  --enable-expert-parallel \
  --trust-remote-code \
  --kv-cache-dtype fp8 \
  --gpu-memory-utilization 0.85 \
  --enable-hybrid-kv-cache-manager --enable-prefix-caching \
  --seed 1024 \
  --compilation-config '{"mode":0,"cudagraph_mode":"FULL_DECODE_ONLY","decode_cudagraph_capture_request_sizes":[1,2,3,4,5,6,7,8,16,32,64,128],"max_decode_cudagraph_capture_tokens":512}' \
  --speculative-config '{"method":"dfly","num_speculative_tokens":5}' \
  --kv-transfer-config '{"kv_connector":"MooncakeConnectorV2","kv_role":"kv_consumer","engine_id":"hy4-dp4-real-replay-20261202","kv_connector_module_path":"hy4_real_p_kv","kv_connector_extra_config":{"transfer_mode":"pull","replay_mode":"replay","replay_store":"/experiment/hy4-decode-cpu-wait-20261202-run02/candidate-run01/kv-store","chunk_pages":32,"verify_readback":true}}' \
  --additional-config '{"enable_mlapo":false,"enable_fused_mc2":0,"multistream_overlap_shared_expert":true,"ascend_compilation_config":{"enable_npugraph_ex":false},"hy4flash_dfly_dp_graph":true,"hy4flash_cann_c8_decode":true,"hy4flash_cann_c8_swa_decode":true,"hy4flash_cann_indexer_decode":true}' \
  --profiler-config '{"profiler":"torch","torch_profiler_dir":"/experiment/hy4-decode-cpu-wait-20261202-run02/candidate-run01/profiles","torch_profiler_with_stack":true,"torch_profiler_with_memory":false}'
