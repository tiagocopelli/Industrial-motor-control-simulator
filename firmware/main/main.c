#include "esp_err.h"
#include "serial_protocol.h"

void app_main(void)
{
    ESP_ERROR_CHECK(protocolo_serial_iniciar());
}
