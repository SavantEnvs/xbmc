// Minimal Kodi runtime for in-process harnesses: the same setup upstream's
// xbmc/test/TestBasicEnvironment.cpp does for kodi-test (app environment, service manager,
// settings, temp profile), without GoogleTest. Done once in LLVMFuzzerInitialize; nothing it
// sets is changed by an input (each input only reads a file it writes into its own scratch dir).
#pragma once

#include "ServiceBroker.h"
#include "ServiceManager.h"
#include "application/AppEnvironment.h"
#include "application/AppParams.h"
#include "application/Application.h"
#include "filesystem/SpecialProtocol.h"
#include "interfaces/AnnouncementManager.h"
#include "messaging/ApplicationMessenger.h"
#include "platform/Filesystem.h"
#include "profiles/ProfileManager.h"
#include "settings/SettingsComponent.h"

#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <system_error>

namespace mayhem_kodi
{
inline std::string g_temp;

// At exit, tear down the way TestBasicEnvironment::TearDown does (CAppEnvironment::TearDown stops
// logging before spdlog's statics go), then leave the service manager itself to the OS: its
// destructor would tear down platform services this minimal setup never created (CPlatform is null).
inline void TearDownAtExit()
{
  g_application.m_ServiceManager->DeinitTesting();
  std::error_code ec;
  std::filesystem::remove_all(g_temp, ec);
  CServiceBroker::UnregisterAnnouncementManager();
  CServiceBroker::UnregisterAppMessenger();
  CAppEnvironment::TearDown();
  (void)g_application.m_ServiceManager.release();
}

inline void SetUp()
{
  // build.sh points this at the configured core build dir, which holds system/ and userdata/.
  setenv("KODI_HOME", MAYHEM_KODI_HOME, 0);
  const auto params = std::make_shared<CAppParams>();
  params->SetUserDirectoriesLocation(UserDirectoriesLocation::TEST);
  CAppEnvironment::SetUp(params);
  CServiceBroker::RegisterAppMessenger(std::make_shared<KODI::MESSAGING::CApplicationMessenger>());
  CServiceBroker::RegisterAnnouncementManager(
      std::make_shared<ANNOUNCEMENT::CAnnouncementManager>());
  g_application.m_ServiceManager.reset(new CServiceManager());

  std::error_code ec;
  g_temp = KODI::PLATFORM::FILESYSTEM::create_temp_directory(ec);
  if (ec)
  {
    fprintf(stderr, "kodi_env: cannot create temp dir\n");
    abort();
  }
  CSpecialProtocol::SetTempPath(g_temp);
  CSpecialProtocol::SetProfilePath(g_temp);
  CSpecialProtocol::SetMasterProfilePath(g_temp);
  const CProfile profile("special://temp");
  CServiceBroker::GetSettingsComponent()->GetProfileManager()->AddProfile(profile);
  CServiceBroker::GetSettingsComponent()->GetProfileManager()->CreateProfileFolders();
  if (!g_application.m_ServiceManager->InitForTesting())
  {
    fprintf(stderr, "kodi_env: InitForTesting failed\n");
    abort();
  }
  atexit(TearDownAtExit);
}

// Overwrites path with exactly the input bytes.
inline void WriteFile(const std::string& path, const uint8_t* data, size_t size)
{
  std::ofstream out(path, std::ios::binary | std::ios::trunc);
  out.write(reinterpret_cast<const char*>(data), static_cast<std::streamsize>(size));
}
} // namespace mayhem_kodi
