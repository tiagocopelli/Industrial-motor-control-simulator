module api_motor
    use, intrinsic :: iso_c_binding
    use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
    use modelo_motor
    implicit none
    private
    type(modelo_motor_t), save :: instancia
    character(len=*), parameter :: VERSAO = '0.2.0'
    public :: motor_inicializar, motor_reiniciar, motor_avancar, motor_ler_rpm, motor_ler_corrente
    public :: motor_ler_torque, motor_definir_carga, motor_ler_versao
contains
    integer(c_int) function motor_inicializar(parametros) bind(C, name='motor_inicializar') result(status)
        type(c_ptr), value :: parametros
        type(parametros_motor_t), pointer :: fornecidos
        type(parametros_motor_t) :: padroes
        if (c_associated(parametros)) then
            call c_f_pointer(parametros, fornecidos)
            call modelo_inicializar(instancia, fornecidos, status)
        else
            call modelo_inicializar(instancia, padroes, status)
        end if
    end function

    integer(c_int) function motor_reiniciar() bind(C, name='motor_reiniciar') result(status)
        call modelo_reiniciar(instancia, status)
    end function

    integer(c_int) function motor_avancar(ciclo_ativo_pct, intervalo_s) bind(C, name='motor_avancar') result(status)
        real(c_double), value :: ciclo_ativo_pct, intervalo_s
        call modelo_avancar(instancia, ciclo_ativo_pct, intervalo_s, status)
    end function

    integer(c_int) function motor_definir_carga(torque_carga_nm) bind(C, name='motor_definir_carga') result(status)
        real(c_double), value :: torque_carga_nm
        call modelo_definir_carga(instancia, torque_carga_nm, status)
    end function

    integer(c_int) function armazenar_medicao(endereco, grandeza) result(status)
        type(c_ptr), value :: endereco
        integer, intent(in) :: grandeza
        real(c_double), pointer :: destino
        real(c_double) :: valor
        status = MOTOR_ARGUMENTO_INVALIDO
        if (.not. c_associated(endereco)) return
        status = MOTOR_NAO_INICIALIZADO
        if (.not. instancia%inicializado) return
        select case (grandeza)
        case (1)
            valor = modelo_rpm(instancia)
        case (2)
            valor = instancia%corrente_a
        case default
            valor = modelo_torque(instancia)
        end select
        status = MOTOR_ERRO_NUMERICO
        if (.not. ieee_is_finite(valor)) return
        call c_f_pointer(endereco, destino)
        destino = valor
        status = MOTOR_OK
    end function

    integer(c_int) function motor_ler_rpm(valor) bind(C, name='motor_ler_rpm') result(status)
        type(c_ptr), value :: valor
        status = armazenar_medicao(valor, 1)
    end function

    integer(c_int) function motor_ler_corrente(valor) bind(C, name='motor_ler_corrente') result(status)
        type(c_ptr), value :: valor
        status = armazenar_medicao(valor, 2)
    end function

    integer(c_int) function motor_ler_torque(valor) bind(C, name='motor_ler_torque') result(status)
        type(c_ptr), value :: valor
        status = armazenar_medicao(valor, 3)
    end function

    integer(c_int) function motor_ler_versao(memoria, capacidade) bind(C, name='motor_ler_versao') result(status)
        type(c_ptr), value :: memoria
        integer(c_size_t), value :: capacidade
        character(kind=c_char), pointer :: bytes(:)
        integer :: i
        status = MOTOR_ARGUMENTO_INVALIDO
        if (.not. c_associated(memoria)) return
        if (capacidade < 0_c_size_t) return
        status = MOTOR_MEMORIA_INSUFICIENTE
        if (capacidade < int(len(VERSAO) + 1, c_size_t)) return
        call c_f_pointer(memoria, bytes, [len(VERSAO) + 1])
        do i = 1, len(VERSAO)
            bytes(i) = char(iachar(VERSAO(i:i)), kind=c_char)
        end do
        bytes(len(VERSAO) + 1) = c_null_char
        status = MOTOR_OK
    end function
end module
