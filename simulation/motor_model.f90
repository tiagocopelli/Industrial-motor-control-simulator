module modelo_motor
    use, intrinsic :: iso_c_binding, only: c_double, c_int
    use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
    use integrador_rk4
    implicit none
    private
    integer(c_int), parameter, public :: MOTOR_OK = 0, MOTOR_NAO_INICIALIZADO = 1
    integer(c_int), parameter, public :: MOTOR_ARGUMENTO_INVALIDO = 2, MOTOR_ERRO_NUMERICO = 3
    integer(c_int), parameter, public :: MOTOR_MEMORIA_INSUFICIENTE = 4, MOTOR_LIMITE_PASSOS = 5
    real(c_double), parameter, public :: MOTOR_PI = acos(-1.0_c_double)
    real(c_double), parameter, public :: MOTOR_PERIODO_NOMINAL = 0.020_c_double
    real(c_double), parameter, public :: MOTOR_MAX_PASSO_INTERNO = 0.001_c_double
    real(c_double), parameter, public :: MOTOR_MAX_INTERVALO = 1.0_c_double

    ! Parâmetros hipotéticos no SI. A ordem dos campos integra a ABI pública C/DLL.
    type, bind(C), public :: parametros_motor_t
        real(c_double) :: tensao_nominal = 24.0_c_double
        real(c_double) :: resistencia = 2.0_c_double
        real(c_double) :: indutancia = 0.01_c_double
        real(c_double) :: inercia = 0.001_c_double
        real(c_double) :: atrito_viscoso = 0.0001_c_double
        real(c_double) :: constante_torque = 0.07_c_double
        real(c_double) :: constante_fcem = 0.07_c_double
        real(c_double) :: torque_carga = 0.0_c_double
    end type

    type, public :: modelo_motor_t
        type(parametros_motor_t) :: parametros
        real(c_double) :: corrente_a = 0.0_c_double
        real(c_double) :: omega_rad_s = 0.0_c_double
        real(c_double) :: tempo_s = 0.0_c_double
        real(c_double) :: carga_inicial = 0.0_c_double
        logical :: inicializado = .false.
    end type
    public :: modelo_inicializar, modelo_reiniciar, modelo_avancar, modelo_definir_carga, parametros_validos
    public :: modelo_rpm, modelo_torque
contains
    logical function parametros_validos(p) result(valido)
        type(parametros_motor_t), intent(in) :: p
        real(c_double) :: valores(8), norma
        valores = [p%tensao_nominal, p%resistencia, p%indutancia, p%inercia, &
                  p%atrito_viscoso, p%constante_torque, p%constante_fcem, p%torque_carga]
        valido = .false.
        if (.not. all(ieee_is_finite(valores))) return
        if (p%tensao_nominal < 0 .or. p%resistencia <= 0 .or. p%indutancia <= 0) return
        if (p%inercia <= 0 .or. p%atrito_viscoso < 0) return
        if (p%constante_torque <= 0 .or. p%constante_fcem <= 0) return
        norma = norma_matriz(p)
        if (.not. ieee_is_finite(norma)) return
        if (norma <= 0) return
        valido = .true.
    end function

    real(c_double) function norma_matriz(p) result(norma)
        type(parametros_motor_t), intent(in) :: p
        norma = max(p%resistencia / p%indutancia + p%constante_fcem / p%indutancia, &
                   p%constante_torque / p%inercia + p%atrito_viscoso / p%inercia)
    end function

    subroutine modelo_inicializar(motor, parametros, status)
        type(modelo_motor_t), intent(inout) :: motor
        type(parametros_motor_t), intent(in) :: parametros
        integer(c_int), intent(out) :: status
        status = MOTOR_ARGUMENTO_INVALIDO
        if (.not. parametros_validos(parametros)) return
        motor%parametros = parametros
        motor%carga_inicial = parametros%torque_carga
        motor%corrente_a = 0
        motor%omega_rad_s = 0
        motor%tempo_s = 0
        motor%inicializado = .true.
        status = MOTOR_OK
    end subroutine

    subroutine modelo_reiniciar(motor, status)
        type(modelo_motor_t), intent(inout) :: motor
        integer(c_int), intent(out) :: status
        status = MOTOR_NAO_INICIALIZADO
        if (.not. motor%inicializado) return
        motor%corrente_a = 0
        motor%omega_rad_s = 0
        motor%tempo_s = 0
        motor%parametros%torque_carga = motor%carga_inicial
        status = MOTOR_OK
    end subroutine

    subroutine modelo_definir_carga(motor, carga, status)
        type(modelo_motor_t), intent(inout) :: motor
        real(c_double), intent(in) :: carga
        integer(c_int), intent(out) :: status
        status = MOTOR_ARGUMENTO_INVALIDO
        if (.not. ieee_is_finite(carga)) return
        status = MOTOR_NAO_INICIALIZADO
        if (.not. motor%inicializado) return
        motor%parametros%torque_carga = carga
        status = MOTOR_OK
    end subroutine

    subroutine derivadas_motor(estado, contexto, derivada, status)
        real(c_double), intent(in) :: estado(:), contexto(:)
        real(c_double), intent(out) :: derivada(:)
        integer, intent(out) :: status
        ! contexto = tensão, R, L, J, b, Kt, Ke, TL; estado = corrente, omega.
        derivada(1) = (contexto(1) - contexto(2) * estado(1) - contexto(7) * estado(2)) / contexto(3)
        derivada(2) = (contexto(6) * estado(1) - contexto(5) * estado(2) - contexto(8)) / contexto(4)
        status = 0
    end subroutine

    subroutine modelo_avancar(motor, ciclo_ativo, intervalo, status, passo_interno_maximo)
        type(modelo_motor_t), intent(inout) :: motor
        real(c_double), intent(in) :: ciclo_ativo, intervalo
        integer(c_int), intent(out) :: status
        real(c_double), intent(in), optional :: passo_interno_maximo
        real(c_double) :: hmax, estado(2), candidato(2), contexto(8), next_time
        integer :: code
        status = MOTOR_ARGUMENTO_INVALIDO
        if (.not. ieee_is_finite(ciclo_ativo) .or. .not. ieee_is_finite(intervalo)) return
        if (ciclo_ativo < 0 .or. ciclo_ativo > 100 .or. intervalo <= 0 .or. intervalo > MOTOR_MAX_INTERVALO) return
        hmax = MOTOR_MAX_PASSO_INTERNO
        if (present(passo_interno_maximo)) hmax = passo_interno_maximo
        if (.not. ieee_is_finite(hmax)) return
        if (hmax <= 0 .or. hmax > MOTOR_MAX_PASSO_INTERNO) return
        status = MOTOR_NAO_INICIALIZADO
        if (.not. motor%inicializado) return
        status = MOTOR_ARGUMENTO_INVALIDO
        if (.not. parametros_validos(motor%parametros)) return
        status = MOTOR_ERRO_NUMERICO
        estado = [motor%corrente_a, motor%omega_rad_s]
        if (.not. all(ieee_is_finite(estado)) .or. .not. ieee_is_finite(motor%tempo_s)) return
        ! Proteção conservadora para este sistema linear: h*||A||_infinito <= 1.
        ! Rejeitar configurações excessivamente rígidas, sem limitar artificialmente os estados crescentes.
        if (min(hmax, intervalo) * norma_matriz(motor%parametros) > 1.0_c_double) return
        next_time = motor%tempo_s + intervalo
        if (.not. ieee_is_finite(next_time)) return
        if (next_time <= motor%tempo_s) return
        associate(p => motor%parametros)
            contexto = [p%tensao_nominal * (ciclo_ativo / 100.0_c_double), p%resistencia, p%indutancia, &
                       p%inercia, p%atrito_viscoso, p%constante_torque, p%constante_fcem, p%torque_carga]
        end associate
        candidato = estado
        call rk4_integrar(derivadas_motor, estado, contexto, intervalo, hmax, candidato, code)
        select case (code)
        case (RK4_OK)
            motor%corrente_a = candidato(1)
            motor%omega_rad_s = candidato(2)
            motor%tempo_s = next_time
            status = MOTOR_OK
        case (RK4_LIMIT)
            status = MOTOR_LIMITE_PASSOS
        case default
            status = MOTOR_ERRO_NUMERICO
        end select
    end subroutine

    real(c_double) function modelo_rpm(motor) result(rpm)
        type(modelo_motor_t), intent(in) :: motor
        rpm = motor%omega_rad_s * (60.0_c_double / (2.0_c_double * MOTOR_PI))
    end function

    real(c_double) function modelo_torque(motor) result(torque)
        type(modelo_motor_t), intent(in) :: motor
        torque = motor%parametros%constante_torque * motor%corrente_a
    end function
end module
