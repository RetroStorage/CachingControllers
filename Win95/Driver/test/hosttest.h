/* Just enough of the miniport headers to run pcache.c against the emulated card (gcc). */
#include <stdint.h>
#include <stddef.h>
#define NTAPI
#define TRUE 1
#define FALSE 0
typedef void VOID, *PVOID; typedef uint8_t UCHAR, BOOLEAN, *PUCHAR, *PBOOLEAN; typedef uint16_t USHORT, *PUSHORT;
typedef uint32_t ULONG, *PULONG; typedef char *PCHAR;
typedef struct { ULONG LowPart; int32_t HighPart; } PHYSICAL_ADDRESS;
typedef struct { PHYSICAL_ADDRESS RangeStart; ULONG RangeLength; BOOLEAN RangeInMemory; } ACCESS_RANGE;
typedef struct { ULONG Length, SystemIoBusNumber, AdapterInterfaceType, BusInterruptLevel, InterruptMode, MaximumTransferLength, AlignmentMask, NumberOfAccessRanges;
    ACCESS_RANGE (*AccessRanges)[]; UCHAR NumberOfBuses; BOOLEAN CachesData, AtdiskPrimaryClaimed, AtdiskSecondaryClaimed; UCHAR MaximumNumberOfTargets, Pad[8]; } PORT_CONFIGURATION_INFORMATION, *PPORT_CONFIGURATION_INFORMATION;
typedef struct _SRB { UCHAR Function, SrbStatus, ScsiStatus, PathId, TargetId, Lun, CdbLength, SenseInfoBufferLength; ULONG SrbFlags, DataTransferLength, TimeOutValue;
    PVOID DataBuffer, SenseInfoBuffer; UCHAR Cdb[16]; } SCSI_REQUEST_BLOCK, *PSCSI_REQUEST_BLOCK;
typedef struct { ULONG HwInitializationDataSize, AdapterInterfaceType; PVOID HwInitialize, HwStartIo, HwInterrupt, HwFindAdapter, HwResetBus, HwAdapterState;
    ULONG DeviceExtensionSize, NumberOfAccessRanges; BOOLEAN MapBuffers, AutoRequestSense; PVOID HwAdapterControl; } HW_INITIALIZATION_DATA;
enum { RequestComplete, NextRequest, RequestTimerCall = 6 };
enum { Isa = 1, Latched = 1, SP_RETURN_NOT_FOUND = 0, SP_RETURN_FOUND = 1, SP_UNTAGGED = 255, SP_INTERNAL_ADAPTER_ERROR = 6 };
#define SP_UNINITIALIZED_VALUE 0xffffffffu
enum { SRB_FUNCTION_EXECUTE_SCSI = 0, SRB_FUNCTION_SHUTDOWN = 7, SRB_FUNCTION_FLUSH = 8, SRB_FUNCTION_ABORT_COMMAND = 16, SRB_FUNCTION_RESET_BUS = 18 };
enum { SRB_STATUS_PENDING = 0, SRB_STATUS_SUCCESS = 1, SRB_STATUS_ABORT_FAILED = 3, SRB_STATUS_ERROR = 4, SRB_STATUS_BUSY = 5, SRB_STATUS_INVALID_REQUEST = 6, SRB_STATUS_SELECTION_TIMEOUT = 10, SRB_STATUS_BUS_RESET = 14, SRB_STATUS_AUTOSENSE_VALID = 128, SRB_FLAGS_DISABLE_AUTOSENSE = 32 };
enum { SCSI_SENSE_MEDIUM_ERROR = 3, SCSI_SENSE_ILLEGAL_REQUEST = 5, SCSI_SENSE_ABORTED_COMMAND = 11 };
enum { SCSIOP_TEST_UNIT_READY = 0, SCSIOP_REZERO_UNIT = 1, SCSIOP_REQUEST_SENSE = 3, SCSIOP_READ6 = 8, SCSIOP_WRITE6 = 10, SCSIOP_SEEK6 = 11, SCSIOP_INQUIRY = 0x12, SCSIOP_RESERVE_UNIT = 0x16,
    SCSIOP_RELEASE_UNIT = 0x17, SCSIOP_MODE_SENSE = 0x1a, SCSIOP_START_STOP_UNIT = 0x1b, SCSIOP_MEDIUM_REMOVAL = 0x1e, SCSIOP_READ_CAPACITY = 0x25, SCSIOP_READ = 0x28, SCSIOP_WRITE = 0x2a,
    SCSIOP_SEEK = 0x2b, SCSIOP_WRITE_VERIFY = 0x2e, SCSIOP_VERIFY = 0x2f, SCSIOP_SYNCHRONIZE_CACHE = 0x35 };
#define ScsiPortConvertPhysicalAddressToUlong(x) ((x).LowPart)
UCHAR ScsiPortReadPortUchar(PUCHAR); USHORT ScsiPortReadPortUshort(PUSHORT); void ScsiPortWritePortUchar(PUCHAR, UCHAR);
void ScsiPortReadPortBufferUshort(PUSHORT, PUSHORT, ULONG); void ScsiPortReadPortBufferUlong(PULONG, PULONG, ULONG);
void ScsiPortWritePortBufferUshort(PUSHORT, PUSHORT, ULONG); void ScsiPortWritePortBufferUlong(PULONG, PULONG, ULONG);
void ScsiPortStallExecution(ULONG); void ScsiPortNotification(int, PVOID, ...); void ScsiPortCompleteRequest(PVOID, UCHAR, UCHAR, UCHAR, UCHAR);
void ScsiPortLogError(PVOID, PSCSI_REQUEST_BLOCK, UCHAR, UCHAR, UCHAR, ULONG, ULONG); PVOID ScsiPortGetDeviceBase(PVOID, ULONG, ULONG, PHYSICAL_ADDRESS, ULONG, BOOLEAN);
void ScsiPortFreeDeviceBase(PVOID, PVOID); PHYSICAL_ADDRESS ScsiPortConvertUlongToPhysicalAddress(ULONG); ULONG ScsiPortInitialize(PVOID, PVOID, HW_INITIALIZATION_DATA *, PVOID);
