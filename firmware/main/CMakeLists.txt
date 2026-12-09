idf_component_register(SRCS "main.c" "serial_protocol.c" "pid.c"
                            "crc16.c" "crc16_xtensa.S" "crc16_benchmark.c"
                            "../../tests/test_crc16.c"
                       INCLUDE_DIRS "."
                       PRIV_REQUIRES freertos esp_driver_uart esp_common esp_timer esp_hw_support)

target_compile_definitions(${COMPONENT_LIB} PRIVATE CRC16_COM_XTENSA=1 CRC16_EMBARCADO=1)
